import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/logging.dart';
import '../data/models/app_settings.dart';
import '../data/models/library_models.dart';
import '../data/repositories/folder_repository.dart';
import '../data/repositories/library_repository.dart';
import '../data/repositories/playlist_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/user_data_repository.dart';
import '../database/isolate_executor.dart';
import '../library/artwork/artwork_repository.dart';
import '../library/scanner/folder_watcher.dart';
import '../library/scanner/scan_models.dart';
import '../library/scanner/scan_service.dart';
import '../platform/desktop_window.dart';
import '../platform/platform_services.dart';
import '../playback/audio_engine.dart';
import '../playback/audio_focus.dart';
import '../playback/equalizer.dart';
import '../playback/just_audio_engine.dart';
import '../playback/media_kit_engine.dart';
import '../playback/media_session.dart';
import '../playback/music_app_engine.dart';
import '../playback/playback_controller.dart';
import '../playback/routing_engine.dart';
import '../playback/system_music_engine.dart';
import '../wheel/wheel_feedback.dart';
import 'services.dart';
import 'settings_controller.dart';

/// Builds every service in dependency order. Failures in optional pieces
/// (media session, click sound, folder watching) are logged and skipped so
/// the player still starts.
Future<AppServices> bootstrap({String? dataDirectoryOverride}) async {
  AppLog.configure();
  final log = AppLog.get('bootstrap');
  final sw = Stopwatch()..start();

  await DesktopWindow.instance.init();

  final support = dataDirectoryOverride ?? (await getApplicationSupportDirectory()).path;
  await Directory(support).create(recursive: true);
  final dbPath = p.join(support, 'library.db');
  final artworkDir = Directory(p.join(support, 'artwork'));

  final db = await IsolateSqlExecutor.spawn(dbPath);
  final settingsRepo = SettingsRepository(db);
  var loaded = await settingsRepo.load();
  // Development aid: merge JSON overrides into settings (never in release).
  const overrides = String.fromEnvironment('WH_SETTINGS_JSON');
  if (!kReleaseMode && overrides.isNotEmpty) {
    loaded = AppSettings.fromJson({...loaded.toJson(), ...(jsonDecode(overrides) as Map).cast<String, Object?>()});
  }
  final settings = SettingsController(settingsRepo, loaded);
  final library = LibraryRepository(db)..grouping = settings.value.artistGrouping;
  final playlists = PlaylistRepository(db);
  final userData = UserDataRepository(db);
  final folders = FolderRepository(db);
  final platform = PlatformServices();

  // Audio session: music playback that respects other apps and calls.
  try {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  } catch (e) {
    log.warning('Audio session configuration failed', e);
  }

  final playback = PlaybackController(
    engine: await createEngine(settings.value.engine),
    library: library,
    userData: userData,
    settings: settingsRepo,
  );
  await playback.init(initial: settings.value);
  await applyEngineSettings(playback.engine, settings.value);

  // Calls, other apps, ducking and headphone unplugging, for every engine.
  try {
    final focus = await AudioFocus.forSession();
    focus.target = playback;
    playback.beforePlay = focus.activate;
  } catch (e) {
    log.warning('Audio focus unavailable', e);
  }

  final artwork = ArtworkRepository(
    db: db,
    library: library,
    directory: artworkDir,
    platformArtwork: (key) => platform.native.artwork(key),
  );

  final scanner = ScanService(
    folders: folders,
    dbPath: dbPath,
    artworkDir: artworkDir.path,
    hideDuplicates: () => !settings.value.showDuplicates,
    artworkLimitBytes: () => settings.value.artworkCacheMb * 1024 * 1024,
    platformMedia: platform.mediaSource(
      includeNonMusic: () => settings.value.includeAndroidNonMusic,
      playProtected: () => settings.value.playProtectedSongs,
      streamCloud: () => settings.value.streamCloudSongs,
      includeMusicApp: () => settings.value.includeMusicAppSongs,
      indexedRoots: () async => [
        for (final f in await folders.all())
          if (!f.excluded && (f.kind == FolderKind.user || f.kind == FolderKind.auto)) f.path,
      ],
    ),
    beforeScan: (list) => platform.restoreFolderAccess(list, folders),
  );

  final feedback = WheelFeedback(
    haptics: () => settings.value.haptics,
    sound: () => settings.value.clickSound,
    volume: () => settings.value.clickVolume,
  );
  unawaited(feedback.init());

  final backlight = BacklightController(() => settings.value.backlightTimerSeconds)..poke();

  FolderWatcher? watcher;
  if (FolderWatcher.supported) {
    watcher = FolderWatcher(onChange: () => unawaited(scanner.scan(trigger: ScanTrigger.watch)));
  }

  final services = AppServices(
    db: db,
    library: library,
    playlists: playlists,
    userData: userData,
    folders: folders,
    settingsRepo: settingsRepo,
    settings: settings,
    scanner: scanner,
    playback: playback,
    artwork: artwork,
    platform: platform,
    feedback: feedback,
    backlight: backlight,
    dataDirectory: support,
    watcher: watcher,
  );

  final equalizer = EqualizerService(() => playback.engine);
  unawaited(equalizer.apply(settings.value));
  var last = settings.value;
  settings.addListener(() {
    final v = settings.value;
    final prev = last;
    last = v;
    if (v.engine != prev.engine) {
      // Hot swap: keeps the queue and position; re-applies DSP settings.
      unawaited(() async {
        await playback.replaceEngine(await createEngine(v.engine));
        await applyEngineSettings(playback.engine, v);
        await equalizer.apply(v);
      }());
      return;
    }
    if (v.equalizerEnabled != prev.equalizerEnabled ||
        v.equalizerPreset != prev.equalizerPreset ||
        !_sameList(v.equalizerGains, prev.equalizerGains)) {
      unawaited(equalizer.apply(v));
    }
    if (v.crossfadeSeconds != prev.crossfadeSeconds || v.replayGain != prev.replayGain) {
      unawaited(applyEngineSettings(playback.engine, v));
    }
    // Re-index so protected / not-downloaded songs become (un)available.
    if (v.playProtectedSongs != prev.playProtectedSongs ||
        v.streamCloudSongs != prev.streamCloudSongs ||
        v.includeMusicAppSongs != prev.includeMusicAppSongs ||
        v.includeAndroidNonMusic != prev.includeAndroidNonMusic) {
      unawaited(scanner.scan());
    }
  });

  _wireSettingsSideEffects(services);
  log.info('Core services ready in ${sw.elapsedMilliseconds} ms');
  return services;
}

bool _sameList(List<double> a, List<double> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Creates the playback engine for [choice]. The universal (FFmpeg) engine
/// falls back to the system engine if its native library cannot load.
/// The engine for [choice]. On iOS it is wrapped in a [RoutingEngine] so
/// synced library songs (`ipod-library://`, which FFmpeg cannot open) play
/// through AVPlayer and protected songs (`applemusic://`) through the
/// system music player.
Future<AudioEngine> createEngine(EngineChoice choice) async {
  final primary = await _createPrimaryEngine(choice);
  if (Platform.isMacOS) {
    // Music-library songs (incl. Apple Music) play through the Music app.
    return RoutingEngine(
      primary: primary,
      route: (uri) => uri.scheme == musicAppScheme ? 1 : 0,
      others: [MusicAppEngine.new],
    );
  }
  if (!Platform.isIOS) return primary;
  return RoutingEngine(
    primary: primary,
    route: (uri) => switch (uri.scheme) {
      appleMusicScheme => 2,
      'ipod-library' => primary is JustAudioEngine ? 0 : 1,
      _ => 0,
    },
    others: [JustAudioEngine.create, SystemMusicEngine.new],
  );
}

Future<AudioEngine> _createPrimaryEngine(EngineChoice choice) async {
  if (choice == EngineChoice.universal) {
    try {
      const probe = String.fromEnvironment('WH_PCM_PROBE');
      return await MediaKitEngine.create(pcmProbePath: !kReleaseMode && probe.isNotEmpty ? probe : null);
    } catch (e, s) {
      AppLog.get('bootstrap').severe('Universal engine unavailable; using system engine', e, s);
    }
  }
  return JustAudioEngine.create();
}

Future<void> applyEngineSettings(AudioEngine engine, AppSettings s) async {
  await engine.setCrossfade(Duration(seconds: s.crossfadeSeconds));
  await engine.setReplayGain(switch (s.replayGain) {
    ReplayGainSetting.off => ReplayGainMode.off,
    ReplayGainSetting.track => ReplayGainMode.track,
    ReplayGainSetting.album => ReplayGainMode.album,
  });
}

/// Work that should not delay the first frame.
Future<void> startBackgroundWork(AppServices s) async {
  final log = AppLog.get('bootstrap');
  s.mediaSession = await createMediaSession(s.playback, s.artwork);

  // Development aid: register an extra library root (never in release).
  const demoRoot = String.fromEnvironment('WH_DEMO_ROOT');
  if (!kReleaseMode && demoRoot.isNotEmpty && Directory(demoRoot).existsSync()) {
    await s.folders.addRoot(demoRoot, kind: FolderKind.user);
  }

  // iOS moves the app container on reinstall and on some updates: follow
  // the app's own Documents folder instead of reporting it offline.
  if (Platform.isIOS) {
    final docs = p.normalize((await getApplicationDocumentsDirectory()).path);
    for (final f in await s.folders.all()) {
      if (f.excluded || f.kind != FolderKind.auto || f.path == docs) continue;
      if (p.basename(f.path) == 'Documents' && !Directory(f.path).existsSync()) {
        await s.folders.relocateRoot(f.id, f.path, docs);
        log.info('App container moved: Documents root relocated');
      }
    }
  }

  // First launch: add the platform's music folder where that is permitted.
  if (s.platform.supportsFolderRoots && !await s.folders.hasAnyRoot()) {
    for (final path in await s.platform.automaticFolders()) {
      await s.folders.addRoot(path, kind: FolderKind.auto);
      log.info('Added automatic folder $path');
    }
  }
  await _refreshWatcher(s);
  s.scanner.libraryChanged.listen((_) => unawaited(_refreshWatcher(s)));

  if (s.settings.value.scanOnLaunch) {
    await Future<void>.delayed(const Duration(milliseconds: 800));
    unawaited(s.scanner.scan(trigger: ScanTrigger.launch));
  }
}

Future<void> _refreshWatcher(AppServices s) async {
  final w = s.watcher;
  if (w == null) return;
  if (!s.settings.value.watchFolders) {
    w.watch(const []);
    return;
  }
  final roots = await s.folders.all();
  w.watch([for (final f in roots) if (!f.excluded && f.isAvailable) f.path]);
}

void _wireSettingsSideEffects(AppServices s) {
  var last = s.settings.value;
  s.settings.addListener(() {
    final now = s.settings.value;
    if (now.artistGrouping != last.artistGrouping) {
      s.library.grouping = now.artistGrouping;
      s.scanner.notifyLibraryChanged();
    }
    if (now.showDuplicates != last.showDuplicates) {
      unawaited(s.library
          .refreshDerived(hideDuplicates: !now.showDuplicates)
          .then((_) => s.scanner.notifyLibraryChanged()));
    }
    if (now.watchFolders != last.watchFolders) unawaited(_refreshWatcher(s));
    if (now.backlightTimerSeconds != last.backlightTimerSeconds) s.backlight.poke();
    last = now;
  });

  // Mirror transport modes and volume into settings so they persist.
  s.playback.state.addListener(() {
    final st = s.playback.state.value;
    final cur = s.settings.value;
    if (st.shuffle != cur.shuffle || st.repeat != cur.repeat || st.volume != cur.volume) {
      s.settings.update((x) => x.copyWith(shuffle: st.shuffle, repeat: st.repeat, volume: st.volume));
    }
  });
}
