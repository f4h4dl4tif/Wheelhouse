import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/app/services.dart';
import 'package:wheelhouse/app/settings_controller.dart';
import 'package:wheelhouse/data/models/app_settings.dart';
import 'package:wheelhouse/data/repositories/settings_repository.dart';
import 'package:wheelhouse/library/artwork/artwork_repository.dart';
import 'package:wheelhouse/library/scanner/scan_service.dart';
import 'package:wheelhouse/navigation/screens.dart';
import 'package:wheelhouse/navigation/wheel_input.dart';
import 'package:wheelhouse/platform/platform_services.dart';
import 'package:wheelhouse/playback/playback_controller.dart';
import 'package:wheelhouse/themes/profiles.dart';
import 'package:wheelhouse/ui/app.dart';
import 'package:wheelhouse/ui/device/click_wheel.dart';
import 'package:wheelhouse/ui/shell/device_shell.dart';
import 'package:wheelhouse/wheel/wheel_feedback.dart';

import '../data/repositories_test.dart' show seed;
import '../support/fake_engine.dart';
import '../support/test_library.dart';

/// Drives the real UI (menus, renderers, shell) with wheel inputs against an
/// in-memory library and a fake audio engine.
void main() {
  late TestLibrary lib;
  late AppServices services;
  late FakeEngine engine;

  Future<void> boot(WidgetTester tester, {String theme = 'gen5'}) async {
    await tester.runAsync(() async {
      lib = await TestLibrary.create();
      seed(lib, 30, albums: 4, artists: 3);
      await lib.library.refreshDerived(hideDuplicates: true);
    });
    engine = FakeEngine();
    final settingsRepo = SettingsRepository(lib.db);
    final initial = AppSettings(themeId: theme, resumePlayback: false, clickSound: false, haptics: false);
    final playback = PlaybackController(
      engine: engine,
      library: lib.library,
      userData: lib.userData,
      settings: settingsRepo,
      isPlayable: (_) => true,
    );
    await tester.runAsync(() => playback.init(initial: initial));
    services = AppServices(
      db: lib.db,
      library: lib.library,
      playlists: lib.playlists,
      userData: lib.userData,
      folders: lib.folders,
      settingsRepo: settingsRepo,
      settings: SettingsController(settingsRepo, initial),
      scanner: ScanService(
        folders: lib.folders,
        dbPath: ':memory:',
        artworkDir: lib.artwork.directory.path,
        hideDuplicates: () => true,
        artworkLimitBytes: () => 1 << 26,
      ),
      playback: playback,
      artwork: ArtworkRepository(db: lib.db, library: lib.library, directory: lib.artwork.directory),
      platform: PlatformServices(),
      feedback: WheelFeedback(haptics: () => false, sound: () => false, volume: () => 0),
      backlight: BacklightController(() => 0),
      dataDirectory: lib.root.path,
    );
    tester.view.physicalSize = const Size(900, 1500);
    tester.view.devicePixelRatio = 2;
    await tester.pumpWidget(WheelhouseApp(services: services));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await services.playback.dispose();
      await services.settings.flush();
      await lib.dispose();
    });
    tester.view.resetPhysicalSize();
  }

  DeviceShellState shell(WidgetTester t) => t.state<DeviceShellState>(find.byType(DeviceShell));

  Future<void> send(WidgetTester t, WheelInput input) async {
    await t.runAsync(() async {
      shell(t).input(input);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('browse Music → Songs and start playback', (t) async {
    await boot(t);
    expect(find.text('Wheelhouse'), findsOneWidget);
    expect(find.text('Music'), findsOneWidget);

    await send(t, const SelectInput()); // Music
    expect(find.text('Artists'), findsWidgets);
    await send(t, const ScrollInput(3)); // Playlists, Artists, Albums, Songs
    await send(t, const SelectInput());
    expect(shell(t).navigator.top.title, 'Songs');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Shuffle Songs'), findsOneWidget);
    expect(find.text('Song 00000'), findsOneWidget);

    await send(t, const ScrollInput(1));
    await send(t, const SelectInput()); // plays Song 00000
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 500));
    expect(shell(t).navigator.top, isA<NowPlayingScreen>());
    expect(engine.playing, isTrue);
    expect(services.playback.state.value.track?.title, 'Song 00000');
    await teardown(t);
  });

  testWidgets('switching theme rebuilds menus but never touches playback', (t) async {
    await boot(t);
    await t.runAsync(() => services.playback.playIds([1, 2, 3]));
    await t.pump(const Duration(milliseconds: 300));
    final loadsBefore = engine.calls.where((c) => c.startsWith('load')).length;

    services.settings.update((s) => s.copyWith(themeId: 'gen1'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Browse'), findsOneWidget, reason: 'gen1 menu hierarchy');
    expect(find.text('Now Playing'), findsNothing, reason: 'gen1 root has no Now Playing item');

    services.settings.update((s) => s.copyWith(themeId: 'modern'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Cover Flow'), findsOneWidget);

    expect(engine.calls.where((c) => c.startsWith('load')).length, loadsBefore);
    expect(engine.playing, isTrue);
    await teardown(t);
  });

  testWidgets('every theme renders its root and Now Playing without errors', (t) async {
    await boot(t);
    await t.runAsync(() => services.playback.playIds([1, 2]));
    for (final id in ['gen1', 'gen2', 'gen3', 'gen4', 'gen5', 'gen6', 'gen7', 'modern']) {
      services.settings.update((s) => s.copyWith(themeId: id));
      await t.pump(const Duration(milliseconds: 400));
      expect(t.takeException(), isNull, reason: 'root of $id');
      shell(t).menus.showNowPlaying();
      await t.pump(const Duration(milliseconds: 500));
      expect(shell(t).navigator.top, isA<NowPlayingScreen>(), reason: id);
      expect(find.text('Song 00000'), findsWidgets, reason: 'track title on $id');
      expect(t.takeException(), isNull, reason: 'now playing of $id');
    }
    await teardown(t);
  });

  testWidgets('theme preview applies only on Select', (t) async {
    await boot(t);
    shell(t).navigator.push(shell(t).menus.settings.themePicker());
    await t.pump(const Duration(milliseconds: 400));
    await send(t, const ScrollInput(-4)); // from gen5 up to gen1
    expect(services.previewTheme.value, 'gen1');
    expect(find.textContaining('Preview: Scroll'), findsOneWidget);
    expect(services.settings.value.themeId, 'gen5');
    await send(t, const MenuInput());
    expect(services.previewTheme.value, isNull);
    expect(services.settings.value.themeId, 'gen5');
    await teardown(t);
  });

  testWidgets('every model has its colours and a Liquid Glass version', (t) async {
    await boot(t);
    await t.runAsync(() => services.playback.playIds([1, 2]));
    for (final theme in themeProfiles) {
      expect(theme.colours.last.name, 'Liquid Glass', reason: theme.id);
      services.settings.update((s) => s.copyWith(themeId: theme.id, themeVariant: theme.glassVariant));
      await t.pump(const Duration(milliseconds: 400));
      expect(t.takeException(), isNull, reason: 'glass root of ${theme.id}');
      shell(t).menus.showNowPlaying();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Song 00000'), findsWidgets, reason: 'glass now playing of ${theme.id}');
      expect(t.takeException(), isNull, reason: 'glass now playing of ${theme.id}');
    }
    await teardown(t);
  });

  testWidgets('choosing a model opens its colours; the colour applies both', (t) async {
    await boot(t);
    shell(t).navigator.push(shell(t).menus.settings.themePicker());
    await t.pump(const Duration(milliseconds: 400));
    await send(t, const ScrollInput(1)); // gen5 -> gen6 (Classic)
    await send(t, const SelectInput());
    expect(shell(t).navigator.top.title, 'Classic');
    expect(find.text('Silver'), findsOneWidget);
    expect(find.text('Liquid Glass'), findsOneWidget);
    await send(t, const ScrollInput(2)); // Silver -> Black -> Liquid Glass
    expect(services.previewTheme.value, 'gen6');
    expect(services.previewVariant.value, 2);
    expect(services.settings.value.themeId, 'gen5', reason: 'nothing applied yet');
    await send(t, const SelectInput());
    expect(services.settings.value.themeId, 'gen6');
    expect(services.settings.value.themeVariant, 2);
    expect(services.previewTheme.value, isNull);
    expect(services.previewVariant.value, isNull);
    await teardown(t);
  });

  testWidgets('Menu in a colour list goes back without applying', (t) async {
    await boot(t);
    shell(t).navigator.push(shell(t).menus.settings.colourPicker('gen5'));
    await t.pump(const Duration(milliseconds: 400));
    await send(t, const ScrollInput(1));
    expect(services.previewVariant.value, 1);
    await send(t, const MenuInput());
    expect(services.previewVariant.value, isNull);
    expect(services.previewTheme.value, isNull);
    expect(services.settings.value.themeVariant, 0);
    await teardown(t);
  });

  for (final glass in [false, true]) {
    testWidgets('the click wheel answers the mouse (glass: $glass)', (t) async {
      await boot(t, theme: 'gen7');
      if (glass) {
        services.settings.update((s) => s.copyWith(themeVariant: themeById('gen7').glassVariant));
        await t.pump(const Duration(milliseconds: 400));
      }
      final wheel = t.getCenter(find.byType(ClickWheel));
      await t.tapAt(wheel); // centre button: Select opens Music
      await t.pump(const Duration(milliseconds: 600));
      expect(shell(t).navigator.top.title, 'Music');
      await teardown(t);
    });
  }
}
