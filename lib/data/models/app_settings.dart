import 'dart:convert';

import '../queries.dart';

enum RepeatMode { off, all, one }

/// Universal = bundled FFmpeg engine; system = the OS decoders.
enum EngineChoice { universal, system }

enum ReplayGainSetting { off, track, album }

/// Every user-facing preference. Theme choice lives here, entirely separate
/// from playback state, playlists and library data.
class AppSettings {
  const AppSettings({
    this.themeId = 'gen5',
    this.themeVariant = 0,
    this.wheelSensitivity = 0.5,
    this.wheelAcceleration = true,
    this.haptics = true,
    this.clickSound = true,
    this.clickVolume = 0.6,
    this.touchScreenNavigation = true,
    this.backlightTimerSeconds = 0,
    this.largeText = false,
    this.showDuplicates = false,
    this.artistGrouping = ArtistGrouping.albumArtist,
    this.scanOnLaunch = true,
    this.watchFolders = true,
    this.includeAndroidNonMusic = false,
    this.playProtectedSongs = true,
    this.streamCloudSongs = false,
    this.includeMusicAppSongs = false,
    this.resumePlayback = true,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
    this.volume = 1.0,
    this.equalizerEnabled = false,
    this.equalizerPreset = 'flat',
    this.equalizerGains = const [],
    this.artworkCacheMb = 256,
    this.miniPlayerOnTop = true,
    this.audiobookStyleResume = false,
    this.engine = EngineChoice.universal,
    this.crossfadeSeconds = 0,
    this.replayGain = ReplayGainSetting.off,
  });

  final String themeId;

  /// Finish/colour variant of the selected theme (e.g. white/black body).
  final int themeVariant;

  /// 0..1 — maps to detents per revolution.
  final double wheelSensitivity;
  final bool wheelAcceleration;
  final bool haptics;
  final bool clickSound;
  final double clickVolume;

  /// Allows tapping list rows on the virtual screen in addition to the wheel.
  final bool touchScreenNavigation;

  /// 0 = always on; otherwise dims the virtual backlight after N seconds.
  final int backlightTimerSeconds;
  final bool largeText;
  final bool showDuplicates;
  final ArtistGrouping artistGrouping;
  final bool scanOnLaunch;
  final bool watchFolders;
  final bool includeAndroidNonMusic;

  /// iOS: play Apple Music subscription (DRM) songs through the system player.
  final bool playProtectedSongs;

  /// iOS: let the system player stream library songs that are not downloaded.
  final bool streamCloudSongs;

  /// macOS: list the Music app's songs (incl. Apple Music) and play them via Music.
  final bool includeMusicAppSongs;
  final bool resumePlayback;
  final bool shuffle;
  final RepeatMode repeat;
  final double volume;
  final bool equalizerEnabled;
  final String equalizerPreset;
  final List<double> equalizerGains;
  final int artworkCacheMb;
  final bool miniPlayerOnTop;
  final bool audiobookStyleResume;
  final EngineChoice engine;

  /// 0 = gapless transitions.
  final int crossfadeSeconds;
  final ReplayGainSetting replayGain;

  AppSettings copyWith({
    String? themeId,
    int? themeVariant,
    double? wheelSensitivity,
    bool? wheelAcceleration,
    bool? haptics,
    bool? clickSound,
    double? clickVolume,
    bool? touchScreenNavigation,
    int? backlightTimerSeconds,
    bool? largeText,
    bool? showDuplicates,
    ArtistGrouping? artistGrouping,
    bool? scanOnLaunch,
    bool? watchFolders,
    bool? includeAndroidNonMusic,
    bool? playProtectedSongs,
    bool? streamCloudSongs,
    bool? includeMusicAppSongs,
    bool? resumePlayback,
    bool? shuffle,
    RepeatMode? repeat,
    double? volume,
    bool? equalizerEnabled,
    String? equalizerPreset,
    List<double>? equalizerGains,
    int? artworkCacheMb,
    bool? miniPlayerOnTop,
    bool? audiobookStyleResume,
    EngineChoice? engine,
    int? crossfadeSeconds,
    ReplayGainSetting? replayGain,
  }) =>
      AppSettings(
        themeId: themeId ?? this.themeId,
        themeVariant: themeVariant ?? this.themeVariant,
        wheelSensitivity: wheelSensitivity ?? this.wheelSensitivity,
        wheelAcceleration: wheelAcceleration ?? this.wheelAcceleration,
        haptics: haptics ?? this.haptics,
        clickSound: clickSound ?? this.clickSound,
        clickVolume: clickVolume ?? this.clickVolume,
        touchScreenNavigation: touchScreenNavigation ?? this.touchScreenNavigation,
        backlightTimerSeconds: backlightTimerSeconds ?? this.backlightTimerSeconds,
        largeText: largeText ?? this.largeText,
        showDuplicates: showDuplicates ?? this.showDuplicates,
        artistGrouping: artistGrouping ?? this.artistGrouping,
        scanOnLaunch: scanOnLaunch ?? this.scanOnLaunch,
        watchFolders: watchFolders ?? this.watchFolders,
        includeAndroidNonMusic: includeAndroidNonMusic ?? this.includeAndroidNonMusic,
        playProtectedSongs: playProtectedSongs ?? this.playProtectedSongs,
        streamCloudSongs: streamCloudSongs ?? this.streamCloudSongs,
        includeMusicAppSongs: includeMusicAppSongs ?? this.includeMusicAppSongs,
        resumePlayback: resumePlayback ?? this.resumePlayback,
        shuffle: shuffle ?? this.shuffle,
        repeat: repeat ?? this.repeat,
        volume: volume ?? this.volume,
        equalizerEnabled: equalizerEnabled ?? this.equalizerEnabled,
        equalizerPreset: equalizerPreset ?? this.equalizerPreset,
        equalizerGains: equalizerGains ?? this.equalizerGains,
        artworkCacheMb: artworkCacheMb ?? this.artworkCacheMb,
        miniPlayerOnTop: miniPlayerOnTop ?? this.miniPlayerOnTop,
        audiobookStyleResume: audiobookStyleResume ?? this.audiobookStyleResume,
        engine: engine ?? this.engine,
        crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
        replayGain: replayGain ?? this.replayGain,
      );

  Map<String, Object?> toJson() => {
        'themeId': themeId,
        'themeVariant': themeVariant,
        'wheelSensitivity': wheelSensitivity,
        'wheelAcceleration': wheelAcceleration,
        'haptics': haptics,
        'clickSound': clickSound,
        'clickVolume': clickVolume,
        'touchScreenNavigation': touchScreenNavigation,
        'backlightTimerSeconds': backlightTimerSeconds,
        'largeText': largeText,
        'showDuplicates': showDuplicates,
        'artistGrouping': artistGrouping.name,
        'scanOnLaunch': scanOnLaunch,
        'watchFolders': watchFolders,
        'includeAndroidNonMusic': includeAndroidNonMusic,
        'playProtectedSongs': playProtectedSongs,
        'streamCloudSongs': streamCloudSongs,
        'includeMusicAppSongs': includeMusicAppSongs,
        'resumePlayback': resumePlayback,
        'shuffle': shuffle,
        'repeat': repeat.name,
        'volume': volume,
        'equalizerEnabled': equalizerEnabled,
        'equalizerPreset': equalizerPreset,
        'equalizerGains': equalizerGains,
        'artworkCacheMb': artworkCacheMb,
        'miniPlayerOnTop': miniPlayerOnTop,
        'audiobookStyleResume': audiobookStyleResume,
        'engine': engine.name,
        'crossfadeSeconds': crossfadeSeconds,
        'replayGain': replayGain.name,
      };

  /// Tolerant decoding: unknown keys are ignored and bad values fall back to
  /// defaults, so a corrupted or older settings blob never blocks launch.
  factory AppSettings.fromJson(Map<String, Object?> j) {
    const d = AppSettings();
    T pick<T>(String key, T fallback) {
      final v = j[key];
      return v is T ? v : fallback;
    }

    double dbl(String key, double fallback) {
      final v = j[key];
      return v is num ? v.toDouble() : fallback;
    }

    E enumOf<E extends Enum>(List<E> values, String key, E fallback) {
      final v = j[key];
      if (v is! String) return fallback;
      for (final e in values) {
        if (e.name == v) return e;
      }
      return fallback;
    }

    return AppSettings(
      themeId: pick('themeId', d.themeId),
      themeVariant: pick('themeVariant', d.themeVariant),
      wheelSensitivity: dbl('wheelSensitivity', d.wheelSensitivity).clamp(0.0, 1.0),
      wheelAcceleration: pick('wheelAcceleration', d.wheelAcceleration),
      haptics: pick('haptics', d.haptics),
      clickSound: pick('clickSound', d.clickSound),
      clickVolume: dbl('clickVolume', d.clickVolume).clamp(0.0, 1.0),
      touchScreenNavigation: pick('touchScreenNavigation', d.touchScreenNavigation),
      backlightTimerSeconds: pick('backlightTimerSeconds', d.backlightTimerSeconds),
      largeText: pick('largeText', d.largeText),
      showDuplicates: pick('showDuplicates', d.showDuplicates),
      artistGrouping: enumOf(ArtistGrouping.values, 'artistGrouping', d.artistGrouping),
      scanOnLaunch: pick('scanOnLaunch', d.scanOnLaunch),
      watchFolders: pick('watchFolders', d.watchFolders),
      includeAndroidNonMusic: pick('includeAndroidNonMusic', d.includeAndroidNonMusic),
      playProtectedSongs: pick('playProtectedSongs', d.playProtectedSongs),
      streamCloudSongs: pick('streamCloudSongs', d.streamCloudSongs),
      includeMusicAppSongs: pick('includeMusicAppSongs', d.includeMusicAppSongs),
      resumePlayback: pick('resumePlayback', d.resumePlayback),
      shuffle: pick('shuffle', d.shuffle),
      repeat: enumOf(RepeatMode.values, 'repeat', d.repeat),
      volume: dbl('volume', d.volume).clamp(0.0, 1.0),
      equalizerEnabled: pick('equalizerEnabled', d.equalizerEnabled),
      equalizerPreset: pick('equalizerPreset', d.equalizerPreset),
      equalizerGains: [
        for (final g in (j['equalizerGains'] is List ? j['equalizerGains'] as List : const []))
          if (g is num) g.toDouble(),
      ],
      artworkCacheMb: pick('artworkCacheMb', d.artworkCacheMb).clamp(32, 4096),
      miniPlayerOnTop: pick('miniPlayerOnTop', d.miniPlayerOnTop),
      audiobookStyleResume: pick('audiobookStyleResume', d.audiobookStyleResume),
      engine: enumOf(EngineChoice.values, 'engine', d.engine),
      crossfadeSeconds: pick('crossfadeSeconds', d.crossfadeSeconds).clamp(0, 12),
      replayGain: enumOf(ReplayGainSetting.values, 'replayGain', d.replayGain),
    );
  }

  String encode() => jsonEncode(toJson());
  static AppSettings decode(String s) {
    try {
      return AppSettings.fromJson((jsonDecode(s) as Map).cast<String, Object?>());
    } catch (_) {
      return const AppSettings();
    }
  }
}
