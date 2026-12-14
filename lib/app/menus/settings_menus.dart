import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';

import '../../core/format.dart';
import '../../core/logging.dart';
import '../../data/models/app_settings.dart';
import '../../data/models/library_models.dart';
import '../../data/queries.dart';
import '../../library/music_app/music_app_import.dart';
import '../../library/scanner/scan_models.dart';
import '../../navigation/extra_screens.dart';
import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import '../../navigation/wheel_input.dart';
import '../../platform/desktop_window.dart';
import '../../platform/native_bridge.dart';
import '../../platform/platform_services.dart';
import '../../playback/equalizer.dart';
import '../../playback/format_support.dart';
import '../../playback/mpv_audio_filters.dart';
import '../../themes/profiles.dart';
import 'menu_builder.dart';

const appVersion = '1.0.0';

/// Settings tree. Every row is functional; platform-specific rows appear
/// only where the feature exists.
class SettingsMenus {
  SettingsMenus(this.b);
  final MenuBuilder b;

  AppSettings get _v => b.s.settings.value;
  void _set(AppSettings Function(AppSettings) f) => b.s.settings.update(f);
  String _onOff(bool v) => v ? 'On' : 'Off';

  /// A settings page whose rows rebuild whenever settings change.
  ListScreen _page(String title, List<MenuRow> Function() rows) {
    final source = AsyncListSource(() async => rows());
    void listener() => unawaited(source.refresh());
    b.s.settings.addListener(listener);
    b.s.playback.state.addListener(listener);
    return _DisposingListScreen(
      title: title,
      source: source,
      onSelect: b.runAction,
      onDispose: () {
        b.s.settings.removeListener(listener);
        b.s.playback.state.removeListener(listener);
      },
    );
  }

  MenuRow _toggle(String label, bool value, AppSettings Function(AppSettings, bool) apply) =>
      MenuRow(label, value: _onOff(value), payload: MenuAction(() async => _set((s) => apply(s, !value))));

  MenuRow _nav(String label, WheelScreen Function() screen, {String? value}) =>
      MenuRow(label, value: value, trailing: RowTrailing.chevron, payload: MenuAction(() async => b.push(screen())));

  MenuRow _action(String label, Future<void> Function() run, {String? value}) =>
      MenuRow(label, value: value, payload: MenuAction(run));

  WheelScreen menu() => _page('Settings', () {
        final theme = themeById(_v.themeId);
        return [
          _nav('Theme', themePicker, value: theme.name),
          _nav('Colour', () => colourPicker(theme.id), value: theme.finish(_v.themeVariant).name),
          _nav('Display', display),
          _nav('Click Wheel', clickWheel),
          _nav('Playback', playback),
          if (b.s.playback.engine.equalizer != null)
            _nav('EQ', equalizer, value: _v.equalizerEnabled ? presetLabel(_v.equalizerPreset) : 'Off'),
          _nav('Library', library),
          _nav('Storage', storage),
          _nav('Audio Formats', formats),
          _nav('Diagnostics', diagnostics),
          _nav('About', about),
          _nav('Reset Settings', () => b.playlists.confirm('Reset all settings?', 'Reset', () async {
                await b.s.settings.reset();
                b.s.showToast('Settings reset');
                b.navigator().pop();
              })),
        ];
      });

  // ------------------------------------------------------------- theme

  WheelScreen themePicker() {
    final ids = [for (final t in themeProfiles) t.id];
    return ThemePickerScreen(
      themeIds: ids,
      currentIndex: ids.indexOf(_v.themeId).clamp(0, ids.length - 1),
      source: StaticListSource([
        for (final t in themeProfiles)
          MenuRow(t.name, detail: t.era, trailing: t.id == _v.themeId ? RowTrailing.check : RowTrailing.none),
      ]),
      onPreview: (id) {
        b.s.previewVariant.value = null;
        b.s.previewTheme.value = id;
      },
      // Choosing a model opens its colours; the pick applies both.
      onApply: (id) => b.push(colourPicker(id, fromThemes: true)),
    );
  }

  /// The colours of one model: its real colourways, then Liquid Glass.
  WheelScreen colourPicker(String themeId, {bool fromThemes = false}) {
    final theme = themeById(themeId);
    final current = themeId == _v.themeId ? _v.themeVariant.clamp(0, theme.colours.length - 1) : 0;
    return ColourPickerScreen(
      title: fromThemes ? theme.name : 'Colour',
      currentIndex: current,
      source: StaticListSource([
        for (var i = 0; i < theme.colours.length; i++)
          MenuRow(
            theme.colours[i].name,
            trailing: themeId == _v.themeId && i == _v.themeVariant ? RowTrailing.check : RowTrailing.none,
          ),
      ]),
      onPreview: (variant) {
        if (variant == null) {
          // Back to the model list (keeps previewing the model) or Settings.
          b.s.previewVariant.value = null;
          if (!fromThemes) b.s.previewTheme.value = null;
          return;
        }
        if (fromThemes || themeId != _v.themeId) b.s.previewTheme.value = themeId;
        b.s.previewVariant.value = variant;
      },
      onApply: (variant) {
        b.s.previewTheme.value = null;
        b.s.previewVariant.value = null;
        final sameModel = themeId == _v.themeId;
        _set((s) => s.copyWith(themeId: themeId, themeVariant: variant));
        // A new model rebuilds the menus from the top; a new colour on the
        // same model returns to Settings.
        if (sameModel) {
          b.navigator().pop();
          if (fromThemes) b.navigator().pop();
          // Popping re-enters the model list, which previews again.
          b.s.previewTheme.value = null;
          b.s.previewVariant.value = null;
        }
      },
    );
  }

  // ----------------------------------------------------------- display

  WheelScreen display() => _page('Display', () => [
        _nav('Backlight Timer', backlightTimer, value: _backlightLabel(_v.backlightTimerSeconds)),
        _toggle('Large Text', _v.largeText, (s, v) => s.copyWith(largeText: v)),
        _toggle('Touch Navigation', _v.touchScreenNavigation, (s, v) => s.copyWith(touchScreenNavigation: v)),
        if (DesktopWindow.supported) ...[
          _action('Full Screen', () => DesktopWindow.instance.toggleFullScreen(),
              value: _onOff(DesktopWindow.instance.fullScreen.value)),
          _action('Mini Player', () => DesktopWindow.instance.setMini(true, onTop: _v.miniPlayerOnTop)),
          _toggle('Mini Player on Top', _v.miniPlayerOnTop, (s, v) => s.copyWith(miniPlayerOnTop: v)),
        ],
      ]);

  static String _backlightLabel(int s) => s == 0 ? 'Always On' : (s < 60 ? '$s Seconds' : '${s ~/ 60} Minute${s >= 120 ? 's' : ''}');

  WheelScreen backlightTimer() => _choice<int>(
        'Backlight Timer',
        const [0, 5, 10, 30, 60, 120],
        _v.backlightTimerSeconds,
        _backlightLabel,
        (s, v) => s.copyWith(backlightTimerSeconds: v),
      );

  ListScreen _choice<T>(
    String title,
    List<T> options,
    T current,
    String Function(T) label,
    AppSettings Function(AppSettings, T) apply,
  ) {
    return ListScreen(
      title: title,
      initialIndex: options.indexOf(current).clamp(0, options.length - 1),
      source: StaticListSource([
        for (final o in options)
          MenuRow(label(o), trailing: o == current ? RowTrailing.check : RowTrailing.none, payload: o),
      ]),
      onSelect: (screen, i, row) {
        _set((s) => apply(s, row!.payload as T));
        b.navigator().pop();
      },
    );
  }

  // --------------------------------------------------------- click wheel

  WheelScreen clickWheel() => _page('Click Wheel', () => [
        _nav('Sensitivity', () => _slider('Sensitivity', _v.wheelSensitivity, 0, 1, 0.1,
            (v) => v < 0.34 ? 'Fine' : (v < 0.67 ? 'Medium' : 'Coarse'),
            (v) => _set((s) => s.copyWith(wheelSensitivity: v))), value: '${(_v.wheelSensitivity * 10).round()}'),
        _toggle('Acceleration', _v.wheelAcceleration, (s, v) => s.copyWith(wheelAcceleration: v)),
        _toggle('Clicker', _v.clickSound, (s, v) => s.copyWith(clickSound: v)),
        _nav('Clicker Volume', () => _slider('Clicker Volume', _v.clickVolume, 0, 1, 0.1,
            (v) => '${(v * 100).round()}%', (v) => _set((s) => s.copyWith(clickVolume: v))),
            value: '${(_v.clickVolume * 100).round()}%'),
        if (Platform.isIOS || Platform.isAndroid)
          _toggle('Haptics', _v.haptics, (s, v) => s.copyWith(haptics: v)),
      ]);

  SliderScreen _slider(String title, double value, double min, double max, double step,
          String Function(double) format, void Function(double) onChanged) =>
      SliderScreen(title: title, value: value, min: min, max: max, step: step, format: format, onChanged: onChanged);

  // ------------------------------------------------------------ playback

  WheelScreen playback() => _page('Playback', () {
        final st = b.s.playback.state.value;
        final engine = b.s.playback.engine;
        return [
          _action('Shuffle', () => b.s.playback.setShuffle(!st.shuffle), value: st.shuffle ? 'Songs' : 'Off'),
          _action('Repeat', () => b.s.playback.cycleRepeat(), value: switch (st.repeat) {
            RepeatMode.off => 'Off',
            RepeatMode.one => 'One',
            RepeatMode.all => 'All',
          }),
          _nav('Volume', () => _slider('Volume', st.volume, 0, 1, 0.05, (v) => '${(v * 100).round()}%',
              (v) => unawaited(b.s.playback.setVolume(v))), value: '${(st.volume * 100).round()}%'),
          if (engine.supportsCrossfade)
            _nav('Crossfade', () => _choice<int>('Crossfade', const [0, 2, 4, 6, 8, 12], _v.crossfadeSeconds,
                _crossfadeLabel, (s, v) => s.copyWith(crossfadeSeconds: v)),
                value: _crossfadeLabel(_v.crossfadeSeconds)),
          if (engine.supportsReplayGain)
            _nav('Sound Check', () => _choice<ReplayGainSetting>('Sound Check', ReplayGainSetting.values,
                _v.replayGain, _replayGainLabel, (s, v) => s.copyWith(replayGain: v)),
                value: _replayGainLabel(_v.replayGain)),
          _nav('Audio Engine', () => _choice<EngineChoice>('Audio Engine', EngineChoice.values, _v.engine,
              _engineLabel, (s, v) => s.copyWith(engine: v)), value: _engineLabel(_v.engine)),
          _toggle('Resume on Launch', _v.resumePlayback, (s, v) => s.copyWith(resumePlayback: v)),
          if (Platform.isIOS) ...[
            // Played by Apple's player: Wheelhouse EQ/crossfade don't apply.
            _toggle('Protected Songs', _v.playProtectedSongs, (s, v) => s.copyWith(playProtectedSongs: v)),
            _toggle('Stream Not-Downloaded', _v.streamCloudSongs, (s, v) => s.copyWith(streamCloudSongs: v)),
          ],
        ];
      });

  static String _crossfadeLabel(int s) => s == 0 ? 'Off (Gapless)' : '$s Seconds';
  static String _replayGainLabel(ReplayGainSetting r) => switch (r) {
        ReplayGainSetting.off => 'Off',
        ReplayGainSetting.track => 'By Song',
        ReplayGainSetting.album => 'By Album',
      };
  static String _engineLabel(EngineChoice e) => switch (e) {
        EngineChoice.universal => 'Universal',
        EngineChoice.system => 'System',
      };

  WheelScreen equalizer() => _page('EQ', () => [
        _toggle('Equalizer', _v.equalizerEnabled, (s, v) => s.copyWith(equalizerEnabled: v)),
        _nav('Custom', customEq,
            value: _v.equalizerPreset == 'custom' && _v.equalizerEnabled ? '\u2713' : null),
        for (final key in equalizerPresets.keys)
          MenuRow(presetLabel(key),
              trailing: _v.equalizerPreset == key && _v.equalizerEnabled ? RowTrailing.check : RowTrailing.none,
              payload: MenuAction(() async => _set((s) => s.copyWith(equalizerPreset: key, equalizerEnabled: true)))),
      ]);

  /// Per-band editor. Starts from the current preset's curve so tweaking a
  /// preset feels natural; editing switches the EQ to Custom.
  WheelScreen customEq() {
    return _page('Custom EQ', () {
      const freqs = universalEqBands;
      final gains = _currentGains(freqs);
      return [
        for (var i = 0; i < freqs.length; i++)
          _nav(_hz(freqs[i]), () => _slider(_hz(freqs[i]), gains[i], -12, 12, 1,
              (v) => '${v > 0 ? '+' : ''}${v.round()} dB', (v) {
            final next = List<double>.of(_currentGains(freqs));
            next[i] = v;
            _set((s) => s.copyWith(equalizerGains: next, equalizerPreset: 'custom', equalizerEnabled: true));
          }), value: '${gains[i] > 0 ? '+' : ''}${gains[i].round()} dB'),
        _action('Reset to Flat', () async => _set((s) => s.copyWith(
            equalizerGains: List.filled(freqs.length, 0), equalizerPreset: 'custom', equalizerEnabled: true))),
      ];
    });
  }

  List<double> _currentGains(List<double> freqs) {
    if (_v.equalizerPreset == 'custom' && _v.equalizerGains.length == freqs.length) return _v.equalizerGains;
    return [for (final f in freqs) presetGainAt(_v.equalizerPreset, f).roundToDouble()];
  }

  static String _hz(double f) => f >= 1000 ? '${(f / 1000).toStringAsFixed(f % 1000 == 0 ? 0 : 1)} kHz' : '${f.round()} Hz';

  // ------------------------------------------------------------- library

  WheelScreen library() => _page('Library', () {
        final status = b.s.scanner.status.value;
        return [
          _nav(Platform.isAndroid ? 'Music Access' : 'Music Folders', folders),
          if (Platform.isMacOS)
            // Lists Apple Music songs too; they play through the Music app.
            _toggle('Apple Music Songs', _v.includeMusicAppSongs, (s, v) => s.copyWith(includeMusicAppSongs: v)),
          if (b.s.platform.supportsMusicAppImport)
            _nav('Import from Music App', () => b.playlists.confirm(
                'Import playlists, ratings and play counts from Music?', 'Import', () async {
                  b.navigator().replaceTop(musicAppImport());
                })),
          _action(status.running ? 'Scanning…' : 'Scan Now', () async {
            if (!b.s.scanner.isRunning) unawaited(b.s.scanner.scan());
            b.push(scanStatus());
          }),
          _nav('Rebuild Library', () => b.playlists.confirm('Re-read all tags?', 'Rebuild', () async {
                unawaited(b.s.scanner.scan(force: true));
                b.navigator().replaceTop(scanStatus());
              })),
          _toggle('Scan on Launch', _v.scanOnLaunch, (s, v) => s.copyWith(scanOnLaunch: v)),
          if (DesktopWindow.supported)
            _toggle('Watch Folders', _v.watchFolders, (s, v) => s.copyWith(watchFolders: v)),
          _action('Group Artists By', () async {
            _set((s) => s.copyWith(
                artistGrouping: s.artistGrouping == ArtistGrouping.albumArtist
                    ? ArtistGrouping.trackArtist
                    : ArtistGrouping.albumArtist));
          }, value: _v.artistGrouping == ArtistGrouping.albumArtist ? 'Album Artist' : 'Track Artist'),
          _toggle('Show Duplicates', _v.showDuplicates, (s, v) => s.copyWith(showDuplicates: v)),
          if (Platform.isAndroid)
            _toggle('Include Other Audio', _v.includeAndroidNonMusic, (s, v) => s.copyWith(includeAndroidNonMusic: v)),
          _nav('Unavailable Songs', unavailable),
          _nav('Clean Up Missing', () => b.playlists.confirm('Remove missing files?', 'Remove', () async {
                final n = await b.s.library.purgeMissing();
                b.s.scanner.notifyLibraryChanged();
                b.s.showToast('Removed ${pluralize(n, 'entry', 'entries')}');
                b.navigator().pop();
              })),
          _nav('Scan History', scanHistory),
        ];
      });

  WheelScreen folders() {
    final platform = b.s.platform;
    late final AsyncListSource source;
    source = AsyncListSource(() async {
      final rows = <MenuRow>[];
      if (Platform.isAndroid) {
        final access = await platform.audioAccess();
        rows.add(MenuRow('System Music Library',
            value: access == AudioAccess.granted ? 'Allowed' : 'Not allowed', enabled: false));
        if (access != AudioAccess.granted) {
          rows.add(_action('Allow Access', () async {
            final r = await platform.audioAccess(request: true);
            if (r == AudioAccess.permanentlyDenied) await platform.openPermissionSettings();
            if (r == AudioAccess.granted) unawaited(b.s.scanner.scan());
            await source.refresh();
          }));
          rows.add(_action('Open App Settings', platform.openPermissionSettings));
        }
      }
      if (Platform.isIOS) {
        final status = await platform.native.mediaLibraryStatus() ?? 'unknown';
        rows.add(_action('Device Music Library', () async {
          final r = await platform.native.requestMediaLibrary();
          if (r == 'authorized') unawaited(b.s.scanner.scan());
          if (r == 'denied') b.s.showToast('Allow access in iOS Settings');
          await source.refresh();
        }, value: switch (status) {
          'authorized' => 'Allowed',
          'denied' || 'restricted' => 'Denied',
          _ => 'Ask',
        }));
      }
      if (platform.supportsFolderFilters) {
        final all = await b.s.folders.all();
        final filters = all.where((f) => !f.excluded && f.kind == FolderKind.mediaStore).length;
        rows.add(MenuRow('Folder Filter', value: filters == 0 ? 'All Music' : '$filters folder${filters == 1 ? '' : 's'}',
            enabled: false));
        rows.add(_action('Only Include a Folder\u2026', () async {
          if (await platform.pickAndAddFolderFilter(b.s.folders) != null) {
            b.s.showToast('Filter added');
            unawaited(b.s.scanner.scan());
          }
          await source.refresh();
        }));
        rows.add(_action('Exclude a Folder\u2026', () async {
          if (await platform.pickAndAddExclusion(b.s.folders)) {
            b.s.showToast('Folder excluded');
            unawaited(b.s.scanner.scan());
          }
          await source.refresh();
        }));
      }
      for (final f in await b.s.folders.all()) {
        rows.add(MenuRow(
          f.excluded
              ? 'Excluded: ${f.displayName}'
              : (f.kind == FolderKind.mediaStore ? 'Only: ${f.displayName}' : f.displayName),
          detail: f.path,
          value: f.excluded || f.kind == FolderKind.mediaStore ? null : (f.isAvailable ? '${f.trackCount}' : 'Offline'),
          trailing: RowTrailing.chevron,
          payload: f,
        ));
      }
      if (platform.supportsFolderRoots) {
        rows.add(_action('Add Folder…', () async {
          final id = await platform.pickAndAddFolder(b.s.folders);
          if (id != null) {
            b.s.showToast('Folder added');
            unawaited(b.s.scanner.scan(trigger: ScanTrigger.folderAdded));
          }
          await source.refresh();
        }));
        rows.add(_action('Exclude a Folder…', () async {
          final picked = Platform.isWindows || Platform.isLinux
              ? null
              : await platform.native.pickFolder();
          if (picked != null) {
            await b.s.folders.addExclusion(picked.path);
            unawaited(b.s.scanner.scan());
          } else if (Platform.isWindows || Platform.isLinux) {
            final id = await platform.pickAndAddFolder(b.s.folders);
            if (id != null) b.s.showToast('Added as a folder; hold Select on it to exclude');
          }
          await source.refresh();
        }));
      }
      return rows;
    });
    return ListScreen(
      title: Platform.isAndroid ? 'Music Access' : 'Music Folders',
      source: source,
      onSelect: (screen, i, row) async {
        final payload = row?.payload;
        if (payload is MenuAction) {
          await payload.run();
        } else if (payload is LibraryFolder) {
          b.push(_folderOptions(payload, source.refresh));
        }
      },
    );
  }

  WheelScreen _folderOptions(LibraryFolder f, Future<void> Function() refresh) => ListScreen(
        title: f.displayName,
        source: StaticListSource([
          MenuRow('Location', detail: f.path, value: f.isAvailable ? null : 'Offline', enabled: false),
          if (!f.excluded)
            _action('Rescan', () async {
              unawaited(b.s.scanner.scan());
              b.navigator().replaceTop(scanStatus());
            }),
          if (!f.excluded)
            _action('Exclude Instead', () async {
              await b.s.folders.remove(f.id);
              await b.s.folders.addExclusion(f.path);
              unawaited(b.s.scanner.scan());
              await refresh();
              b.navigator().pop();
            }),
          _nav(f.excluded ? 'Remove Exclusion' : (f.kind == FolderKind.mediaStore ? 'Remove Filter' : 'Remove from Library'),
              () => b.playlists.confirm(
                f.excluded || f.kind == FolderKind.mediaStore ? 'Remove this rule?' : 'Remove folder and its songs?',
                'Remove',
                () async {
                  await b.s.folders.remove(f.id);
                  await b.s.library.refreshDerived(hideDuplicates: !_v.showDuplicates);
                  b.s.scanner.notifyLibraryChanged();
                  if (f.excluded || f.kind == FolderKind.mediaStore) unawaited(b.s.scanner.scan());
                  await refresh();
                  b.navigator()
                    ..pop()
                    ..pop();
                },
              )),
        ]),
        onSelect: b.runAction,
      );

  /// Live scan progress. Select cancels a running scan.
  WheelScreen scanStatus() {
    late final InfoScreen screen;
    void listener() => unawaited(screen.reload());
    screen = _LiveInfoScreen('Library Scan', () async {
      final st = b.s.scanner.status.value;
      final p = st.progress;
      final last = st.lastSummary;
      return [
        ('Status', st.running ? _phase(p?.phase) : (st.lastError != null ? 'Failed' : 'Idle')),
        if (st.running && p != null) ...[
          ('Files found', '${p.filesSeen}'),
          ('Indexed', '${p.processed}'),
          if (p.pending > 0) ('Remaining', '${p.pending}'),
          ('Added', '${p.added}'),
          ('Updated', '${p.updated}'),
          if (p.currentPath != null) ('Folder', p.currentPath!.split(Platform.pathSeparator).last),
          ('', 'Press Select to cancel'),
        ],
        if (!st.running && last != null) ...[
          ('Last scan', last.status),
          ('Files', '${last.filesSeen}'),
          ('Added', '${last.added}'),
          ('Updated', '${last.updated}'),
          ('Moved', '${last.moved}'),
          ('Removed', '${last.removed}'),
          ('Offline', '${last.offline}'),
          ('Errors', '${last.errors}'),
          ('Time', '${(last.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s'),
        ],
        if (st.lastError != null) ('Error', st.lastError!),
      ];
    }, onSelect: () {
      if (b.s.scanner.isRunning) unawaited(b.s.scanner.cancel());
    }, onDispose: () => b.s.scanner.status.removeListener(listener));
    b.s.scanner.status.addListener(listener);
    return screen;
  }

  /// Reads the Music app library once and applies it; shows the outcome.
  WheelScreen musicAppImport() {
    Future<List<(String, String)>>? run;
    Future<List<(String, String)>> work() async {
      try {
        final snap = await b.s.platform.readMusicAppLibrary();
        if (snap == null) return [('Status', 'Not available on this device')];
        if (snap.favoritesError != null) {
          AppLog.get('settings').warning('Music favourites: ${snap.favoritesError}');
        }
        final r = await MusicAppImporter(b.s.db).apply(snap);
        b.s.scanner.notifyLibraryChanged();
        b.s.showToast(r.playlistsImported == 0 && r.matched == 0
            ? 'Nothing to import'
            : 'Imported ${pluralize(r.playlistsImported, 'playlist', 'playlists')}');
        return [
          ('Status', 'Done'),
          ('Playlists', '${r.playlistsImported}'),
          if (r.playlistsUpdated > 0) ('Updated', '${r.playlistsUpdated}'),
          if (r.smartSnapshots > 0) ('Smart, as lists', '${r.smartSnapshots}'),
          if (r.playlistsSkipped > 0) ('Skipped (no songs)', '${r.playlistsSkipped}'),
          ('Songs matched', '${r.matched} of ${r.musicSongs}'),
          ('Ratings', '${r.ratings}'),
          ('Play counts', '${r.playCounts}'),
          if (snap.favoritesError == null || snap.loved.isNotEmpty)
            ('Favourites', '${r.favorites}')
          else if (snap.favoritesError == 'denied') ...[
            ('Favourites', 'Not allowed'),
            ('', 'Allow Wheelhouse to control Music in System Settings > Privacy & Security > Automation'),
          ] else ...[
            ('Favourites', 'Unavailable'),
            ('Reason', snap.favoritesError!),
          ],
          if (r.unmatchedProtected > 0) ('Subscription/cloud', '${r.unmatchedProtected}'),
          if (r.unmatchedNotIndexed > 0) ...[
            ('Not in library', '${r.unmatchedNotIndexed}'),
            for (final f in r.suggestedFolders) ('Add folder', f.split(Platform.pathSeparator).last),
            ('', 'Add it in Music Folders, then import again'),
          ],
        ];
      } on MusicAppUnavailable catch (e) {
        AppLog.get('settings').warning('Music import failed: $e');
        return [
          ('Status', 'Could not open Music library'),
          ('Reason', e.message),
          ('', 'Allow Wheelhouse in System Settings > Privacy & Security > Media & Apple Music'),
        ];
      }
    }

    return _OneShotInfoScreen('Import from Music', () => run ??= work());
  }

  static String _phase(ScanPhase? p) => switch (p) {
        ScanPhase.preparing || null => 'Preparing…',
        ScanPhase.discovering => 'Finding music…',
        ScanPhase.indexing => 'Reading tags…',
        ScanPhase.finalizing => 'Finishing…',
        ScanPhase.done => 'Done',
      };

  WheelScreen unavailable() => ListScreen(
        title: 'Unavailable',
        source: AsyncListSource(() async {
          final list = await b.s.library.unavailableTracks();
          if (list.isEmpty) return const [MenuRow('Everything is available', enabled: false)];
          return [
            for (final t in list)
              MenuRow(t.title, detail: MenuBuilder.reasonLabel(t.unavailableReason),
                  value: MenuBuilder.reasonLabel(t.unavailableReason), payload: t),
          ];
        }),
        onSelect: (screen, i, row) {
          final t = row?.payload;
          if (t is Track) b.push(b.trackInfo(t));
        },
      );

  WheelScreen scanHistory() => ListScreen(
        title: 'Scan History',
        source: AsyncListSource(() async {
          final list = await b.s.folders.scanHistory();
          if (list.isEmpty) return const [MenuRow('No scans yet', enabled: false)];
          return [
            for (final r in list)
              MenuRow(_date(r.startedAt),
                  value: r.status == 'completed' ? '+${r.added} -${r.removed}' : r.status, payload: r),
          ];
        }),
        onSelect: (screen, i, row) {
          final r = row?.payload;
          if (r is! ScanRecord) return;
          b.push(InfoScreen('Scan', () async => [
                ('Started', _date(r.startedAt)),
                ('Trigger', r.trigger),
                ('Status', r.status),
                ('Files', '${r.filesSeen}'),
                ('Added', '${r.added}'),
                ('Updated', '${r.updated}'),
                ('Moved', '${r.moved}'),
                ('Removed', '${r.removed}'),
                ('Offline', '${r.offline}'),
                ('Errors', '${r.errors}'),
                if (r.errorSample != null) ('First error', r.errorSample!),
              ]));
        },
      );

  static String _date(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  // ------------------------------------------------------------- storage

  WheelScreen storage() {
    return _page('Storage', () => [
          _nav('Artwork Cache Limit', () => _choice<int>(
                'Artwork Cache',
                const [64, 128, 256, 512, 1024, 2048],
                _v.artworkCacheMb,
                (v) => v >= 1024 ? '${v ~/ 1024} GB' : '$v MB',
                (s, v) => s.copyWith(artworkCacheMb: v),
              ), value: _v.artworkCacheMb >= 1024 ? '${_v.artworkCacheMb ~/ 1024} GB' : '${_v.artworkCacheMb} MB'),
          _nav('Artwork Cache Usage', () => InfoScreen('Artwork Cache', () async {
                final u = await b.s.artwork.usage();
                return [('Images', '${u.files}'), ('Size', formatBytes(u.bytes)), ('Limit', '${_v.artworkCacheMb} MB')];
              })),
          _nav('Clear Artwork Cache', () => b.playlists.confirm('Clear cached artwork?', 'Clear', () async {
                await b.s.artwork.clear();
                b.s.showToast('Artwork cache cleared');
                b.navigator().pop();
              })),
          _nav('Clear Listening History', () => b.playlists.confirm('Clear plays and history?', 'Clear', () async {
                await b.s.userData.clearHistory();
                b.s.scanner.notifyLibraryChanged();
                b.s.showToast('History cleared');
                b.navigator().pop();
              })),
        ]);
  }

  // ---------------------------------------------------------------- info

  WheelScreen formats() => InfoScreen('Audio Formats', () async => [
        for (final f in formatSupportForPlatform(bundledDecoders: b.s.playback.engine.bundledDecoders))
          (f.format, '${switch (f.support) { Support.yes => 'Yes', Support.no => 'No', Support.partial => 'Varies' }} · ${f.note}'),
      ]);

  WheelScreen diagnostics() => InfoScreen('Diagnostics', () async {
        final records = AppLog.recent.reversed.take(120);
        return [
          for (final r in records)
            ('${r.time.hour.toString().padLeft(2, '0')}:${r.time.minute.toString().padLeft(2, '0')} '
                '${r.level >= Level.WARNING ? '!' : ''}${r.loggerName}', r.message),
        ];
      });

  WheelScreen libraryInfo() => InfoScreen('Library', () async {
        final st = await b.s.library.stats();
        final formats = await b.s.library.formatCounts();
        return [
          ('Songs', '${st.songs}'),
          ('Albums', '${st.albums}'),
          ('Artists', '${st.artists}'),
          ('Playing time', _longDuration(st.totalDuration)),
          ('Size', formatBytes(st.totalBytes)),
          if (st.duplicates > 0) ('Duplicates', '${st.duplicates}'),
          if (st.unavailable > 0) ('Unavailable', '${st.unavailable}'),
          for (final e in formats.entries) (e.key.toUpperCase(), '${e.value}'),
        ];
      });

  static String _longDuration(Duration d) {
    if (d.inHours >= 48) return '${d.inDays} days';
    if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes.remainder(60)} min';
    return '${d.inMinutes} min';
  }

  WheelScreen about() => InfoScreen('About', () async {
        final st = await b.s.library.stats();
        final count = await b.s.library.count(const AllSongsQuery());
        return [
          ('Wheelhouse', appVersion),
          ('Songs', '$count'),
          ('Playing time', _longDuration(st.totalDuration)),
          ('Platform', b.s.platform.platformName),
          ('Audio engine', b.s.playback.engine.name),
          ('Privacy', 'Offline · no accounts · no tracking'),
          ('Fonts', 'Pixelify Sans, Source Sans 3, Inter (SIL OFL)'),
          ('Notice', 'Independent project; not affiliated with Apple Inc.'),
        ];
      });
}

class _DisposingListScreen extends ListScreen {
  _DisposingListScreen({
    required super.title,
    required super.source,
    required super.onSelect,
    required this.onDispose,
  });
  final void Function() onDispose;

  @override
  void dispose() {
    onDispose();
    super.dispose();
  }
}

class _LiveInfoScreen extends InfoScreen {
  _LiveInfoScreen(super.title, super.loader, {required this.onSelect, required this.onDispose});
  final void Function() onSelect;
  final void Function() onDispose;

  @override
  bool handle(WheelInput input) {
    if (input is SelectInput) {
      onSelect();
      return true;
    }
    return super.handle(input);
  }

  @override
  void dispose() {
    onDispose();
    super.dispose();
  }
}

/// Shows a placeholder line until its (single) load completes.
class _OneShotInfoScreen extends InfoScreen {
  _OneShotInfoScreen(super.title, super.loader) {
    if (lines.isEmpty) lines = const [('Status', 'Reading Music library\u2026')];
  }
}
