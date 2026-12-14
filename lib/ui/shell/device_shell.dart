import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/menus/menu_builder.dart';
import '../../app/services.dart';
import '../../data/models/app_settings.dart';
import '../../library/scanner/scan_models.dart';
import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import '../../navigation/wheel_input.dart';
import '../../navigation/wheel_navigator.dart';
import '../../platform/desktop_window.dart';
import '../../platform/platform_services.dart';
import '../../themes/profiles.dart';
import '../../themes/theme_profile.dart';
import '../../wheel/wheel_engine.dart';
import '../device/click_wheel.dart';
import '../device/device_body.dart';
import '../display/display_view.dart';

/// Lays out the device (body, display, wheel) for the current window and
/// routes every input source into the navigator.
class DeviceShell extends StatefulWidget {
  const DeviceShell({super.key, required this.services});
  final AppServices services;

  @override
  State<DeviceShell> createState() => DeviceShellState();
}

class DeviceShellState extends State<DeviceShell> {
  AppServices get s => widget.services;

  late final WheelEngine _engine = WheelEngine(
    sensitivity: s.settings.value.wheelSensitivity,
    acceleration: s.settings.value.wheelAcceleration,
  );
  final ScrollToDetents _scroll = ScrollToDetents();
  late final MenuBuilder menus = MenuBuilder(s, () => navigator);
  late WheelNavigator navigator;
  late String _builtTheme;
  final FocusNode _focus = FocusNode(debugLabel: 'device');
  StreamSubscription<void>? _librarySub;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _builtTheme = s.settings.value.themeId;
    navigator = _createNavigator(themeById(_builtTheme));
    s.settings.addListener(_onSettings);
    _librarySub = s.scanner.libraryChanged.listen((_) => menus.refreshAll());
    WidgetsBinding.instance.addPostFrameCallback((_) => _onboarding());
  }

  @override
  void dispose() {
    s.settings.removeListener(_onSettings);
    _librarySub?.cancel();
    navigator.dispose();
    _focus.dispose();
    super.dispose();
  }

  WheelNavigator _createNavigator(ThemeProfile p) => WheelNavigator(
        root: menus.root(p),
        transport: TransportActions(
          playPause: () {
            if (!s.playback.state.value.hasTrack && s.playback.queue.isEmpty) {
              s.showToast('Choose something to play');
              return;
            }
            unawaited(s.playback.togglePlayPause());
          },
          next: () => unawaited(s.playback.next()),
          previous: () => unawaited(s.playback.previous()),
          scanStart: (forward) => s.playback.startScanning(forward: forward),
          scanEnd: s.playback.stopScanning,
        ),
      );

  void _onSettings() {
    final v = s.settings.value;
    _engine
      ..sensitivity = v.wheelSensitivity
      ..acceleration = v.wheelAcceleration;
    if (v.themeId != _builtTheme) {
      // New generation → new menu hierarchy. Playback is untouched.
      final wasPlayingView = navigator.top is NowPlayingScreen;
      final old = navigator;
      _builtTheme = v.themeId;
      setState(() {
        navigator = _createNavigator(themeById(v.themeId));
        if (wasPlayingView) navigator.push(menus.nowPlaying());
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    } else {
      setState(() {});
    }
  }

  /// Android: ask for music access up front with a clear explanation.
  Future<void> _onboarding() async {
    if (!Platform.isAndroid) return;
    final access = await s.platform.audioAccess();
    if (access == AudioAccess.granted) {
      await s.platform.requestNotificationPermission();
      return;
    }
    late final ListScreen screen;
    screen = ListScreen(
      title: 'Music Access',
      source: StaticListSource([
        MenuRow('Allow access to music', payload: MenuAction(() async {
          final r = await s.platform.audioAccess(request: true);
          if (r == AudioAccess.granted) {
            await s.platform.requestNotificationPermission();
            unawaited(s.scanner.scan(trigger: ScanTrigger.manual));
            navigator.pop();
          } else if (r == AudioAccess.permanentlyDenied) {
            s.showToast('Enable Music access in Settings');
            await s.platform.openPermissionSettings();
          } else {
            s.showToast('Wheelhouse needs access to list your music');
          }
        })),
        MenuRow('Open App Settings', payload: MenuAction(s.platform.openPermissionSettings)),
        const MenuRow('Not now', payload: 'skip'),
      ]),
      onSelect: (sc, i, row) async {
        final p = row?.payload;
        if (p is MenuAction) await p.run();
        if (p == 'skip') navigator.pop();
      },
    );
    navigator.push(screen);
  }

  // ------------------------------------------------------------------ input

  void input(WheelInput i) {
    s.backlight.poke();
    navigator.handle(i);
  }

  void _detent() {
    s.backlight.poke();
    s.feedback.detent();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) {
      if (e.logicalKey == LogicalKeyboardKey.bracketLeft || e.logicalKey == LogicalKeyboardKey.bracketRight) {
        input(const ScanEndInput());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final meta = HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed;
    final repeat = e is KeyRepeatEvent;
    final inText = navigator.top is TextEntryScreen;

    void scroll(int n) {
      final tick = _engine.feedDetents(n.toDouble(), repeat ? const Duration(milliseconds: 35) : const Duration(milliseconds: 200));
      _detent();
      input(ScrollInput(tick.steps == 0 ? n : tick.steps, detents: n));
    }

    if (k == LogicalKeyboardKey.arrowDown) return _h(() => scroll(1));
    if (k == LogicalKeyboardKey.arrowUp) return _h(() => scroll(-1));
    if (k == LogicalKeyboardKey.pageDown) return _h(() => input(const ScrollInput(8)));
    if (k == LogicalKeyboardKey.pageUp) return _h(() => input(const ScrollInput(-8)));
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      if (repeat) return KeyEventResult.handled;
      return _h(() => input(shift ? const SelectHoldInput() : (inText ? const CharacterInput('\n') : const SelectInput())));
    }
    if (k == LogicalKeyboardKey.arrowRight && !meta) return _h(() => input(const SelectInput()));
    if (k == LogicalKeyboardKey.escape || (k == LogicalKeyboardKey.arrowLeft && !meta)) {
      if (DesktopWindow.instance.mini.value && k == LogicalKeyboardKey.escape) {
        unawaited(DesktopWindow.instance.setMini(false));
        return KeyEventResult.handled;
      }
      return _h(() => input(shift ? const MenuHoldInput() : const MenuInput()));
    }
    if (k == LogicalKeyboardKey.home) return _h(() => input(const MenuHoldInput()));
    if (k == LogicalKeyboardKey.backspace || k == LogicalKeyboardKey.delete) return _h(() => input(const BackspaceInput()));
    if (k == LogicalKeyboardKey.mediaPlayPause || (k == LogicalKeyboardKey.space && !inText)) {
      return _h(() => input(const PlayPauseInput()));
    }
    if (k == LogicalKeyboardKey.mediaTrackNext || (meta && k == LogicalKeyboardKey.arrowRight)) {
      return _h(() => input(const NextInput()));
    }
    if (k == LogicalKeyboardKey.mediaTrackPrevious || (meta && k == LogicalKeyboardKey.arrowLeft)) {
      return _h(() => input(const PreviousInput()));
    }
    if (!inText && k == LogicalKeyboardKey.bracketRight && !repeat) return _h(() => input(const ScanStartInput(forward: true)));
    if (!inText && k == LogicalKeyboardKey.bracketLeft && !repeat) return _h(() => input(const ScanStartInput(forward: false)));
    if (meta && k == LogicalKeyboardKey.keyF) return _h(() => unawaited(DesktopWindow.instance.toggleFullScreen()));
    if (meta && k == LogicalKeyboardKey.keyM && DesktopWindow.supported) {
      return _h(() => unawaited(DesktopWindow.instance.setMini(!DesktopWindow.instance.mini.value,
          onTop: s.settings.value.miniPlayerOnTop)));
    }
    if (!meta) {
      final ch = e.character;
      if (ch != null && ch.length == 1 && ch.trim().isNotEmpty || (inText && ch == ' ')) {
        return _h(() => input(CharacterInput(inText ? ch!.toUpperCase() : ch!)));
      }
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _h(void Function() f) {
    f();
    return KeyEventResult.handled;
  }

  Future<void> _onDrop(List<String> paths) async {
    final n = await s.platform.addDroppedPaths(s.folders, paths);
    if (n == 0) {
      s.showToast('Drop a folder of music');
      return;
    }
    s.showToast(n == 1 ? 'Folder added' : '$n folders added');
    unawaited(s.scanner.scan(trigger: ScanTrigger.folderAdded));
  }

  // ----------------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) {
    final win = DesktopWindow.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([s.previewTheme, s.previewVariant, win.mini, win.fullScreen]),
      builder: (context, _) {
        final settings = s.settings.value;
        final preview = s.previewTheme.value;
        final base = themeById(preview ?? settings.themeId);
        final variant = s.previewVariant.value ??
            (preview == null || preview == settings.themeId ? settings.themeVariant : 0);
        var finish = base.finish(variant);
        var profile = base;
        if (finish.glass) {
          // Liquid Glass follows the system's light or dark appearance.
          final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
          finish = dark ? liquidGlassDarkFinish : liquidGlassFinish;
          profile = base.liquidGlass(dark: dark);
        }
        return _buildDevice(context, profile, finish, settings, preview != null, win.mini.value, win.fullScreen.value);
      },
    );
  }

  /// Last glass geometry sent to the native window (avoids repeat calls).
  String? _glassKey;

  void _syncWindow(DeviceGeometry g, BodyFinish finish, Rect? deviceRect) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final win = DesktopWindow.instance;
      unawaited(win.fitDevice(g.heightMm, g.aspect));
      final glass = finish.glass && deviceRect != null;
      final key = glass ? '$deviceRect ${g.cornerRadius} ${finish.dark}' : 'none';
      if (key == _glassKey) return;
      _glassKey = key;
      unawaited(win.setGlass(glass ? deviceRect : null,
          radius: glass ? deviceRect.width * g.cornerRadius : 0, dark: finish.dark));
    });
  }

  Widget _buildDevice(
    BuildContext context,
    ThemeProfile profile,
    BodyFinish finish,
    AppSettings settings,
    bool previewing,
    bool mini,
    bool fullScreen,
  ) {
    final media = MediaQuery.of(context);
    final mobile = Platform.isIOS || Platform.isAndroid;
    final phone = mobile && media.size.shortestSide < 600;
    // On the desktop the window is the device: nothing else is drawn.
    final bare = DesktopWindow.supported && !fullScreen;
    final g = profile.geometry;

    Widget content = LayoutBuilder(builder: (context, box) {
      final pad = phone || bare ? 0.0 : 24.0;
      final banner = previewing && !phone && !bare; // reserves room above the device
      final maxW = box.maxWidth - pad * 2;
      final maxH = box.maxHeight - pad * 2 - (banner ? 34 : 0);
      var h = maxH;
      var w = h * g.aspect;
      if (w > maxW) {
        w = maxW;
        h = w / g.aspect;
      }
      final device = Size(w, h);
      if (DesktopWindow.supported) {
        final rect = Rect.fromLTWH((box.maxWidth - w) / 2, (box.maxHeight - h) / 2, w, h);
        _syncWindow(g, finish, bare ? rect : null);
      }
      final body = _device(profile, finish, settings, device, fullBleed: phone, mini: mini);
      return Stack(children: [
        Center(
          child: phone || bare
              ? body
              : DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(w * g.cornerRadius),
                    boxShadow: const [
                      BoxShadow(color: Color(0x80000000), blurRadius: 40, offset: Offset(0, 18)),
                      BoxShadow(color: Color(0x40000000), blurRadius: 8, offset: Offset(0, 3)),
                    ],
                  ),
                  child: body,
                ),
        ),
        if (previewing)
          Positioned(
            // On the bare desktop device the notice sits on the chin.
            top: bare ? null : (phone ? media.padding.top + 4 : 8),
            bottom: bare ? h * 0.012 : null,
            left: 0,
            right: 0,
            child: IgnorePointer(child: Center(child: _PreviewBanner(profile: profile, compact: bare))),
          ),
      ]);
    });

    content = WheelScrollListener(
      converter: _scroll,
      engine: _engine,
      onInput: input,
      onDetent: _detent,
      child: content,
    );

    if (DesktopWindow.supported) {
      content = DropTarget(
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (d) {
          setState(() => _dragging = false);
          unawaited(_onDrop([for (final f in d.files) f.path]));
        },
        child: Stack(children: [
          content,
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xAA4C9AFF), width: 3),
                    borderRadius: BorderRadius.circular(18),
                    color: const Color(0x1A4C9AFF),
                  ),
                ),
              ),
            ),
        ]),
      );
    }

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      // On a phone the body fills the whole screen, status bar and home
      // indicator areas included, so there is no seam around the device.
      child: DecoratedBox(
        decoration: phone
            ? BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: finish.screenFill),
              )
            : BoxDecoration(color: bare ? const Color(0x00000000) : finish.backdrop),
        child: phone ? SafeArea(child: content) : content,
      ),
    );
  }

  Widget _device(ThemeProfile p, BodyFinish finish, AppSettings settings, Size size,
      {required bool fullBleed, bool mini = false}) {
    final g = p.geometry;
    final w = size.width;
    final h = size.height;
    final screenW = g.screen.width * w;
    final screenH = screenW * p.screenSize.height / p.screenSize.width;
    final screenRect = Rect.fromLTWH(g.screen.left * w, g.screen.top * h, screenW, screenH);
    final wheelD = g.wheelRadius * 2 * w;
    final wheel = ClickWheel(
      kind: p.wheel,
      finish: finish,
      wheelDiameter: wheelD,
      centerRatio: g.centerRadius / g.wheelRadius,
      engine: _engine,
      onInput: input,
      onDetent: _detent,
      onPress: s.feedback.press,
    );
    final wheelCenter = Offset(w / 2, g.wheelCenterY * h);

    return SizedBox(
      width: w,
      height: h,
      child: Stack(children: [
        Positioned.fill(
          // The body itself is the handle for moving the window.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: DesktopWindow.supported ? (_) => unawaited(DesktopWindow.instance.startDrag()) : null,
            onDoubleTap: mini ? () => unawaited(DesktopWindow.instance.setMini(false)) : null,
            child: CustomPaint(
              painter: DeviceBodyPainter(
                finish: finish,
                geometry: g,
                screenRect: screenRect,
                fullBleed: fullBleed,
                nativeGlass: Platform.isMacOS,
              ),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: screenRect,
          child: Stack(children: [
            Positioned.fill(
              child: FittedBox(
                fit: BoxFit.fill,
                child: DisplayView(
                  profile: p,
                  navigator: navigator,
                  services: s,
                  largeText: settings.largeText,
                  touchNavigation: settings.touchScreenNavigation,
                  onInput: input,
                ),
              ),
            ),
            if (p.family != ScreenFamily.glass) Positioned.fill(child: DisplayGlass(profile: p)),
          ]),
        ),
        if (p.wheel == WheelKind.touchButtonRow && g.buttonRowY != null)
          Positioned(
            left: w * 0.1,
            width: w * 0.8,
            top: g.buttonRowY! * h - (w * 0.8 / 5.2 * 1.1) / 2,
            child: ValueListenableBuilder<bool>(
              valueListenable: s.backlight,
              builder: (context, lit, _) => TouchButtonRow(
                finish: finish,
                width: w * 0.8,
                lit: lit,
                onInput: input,
                onPress: s.feedback.press,
              ),
            ),
          ),
        Positioned(
          left: wheelCenter.dx - wheel.size / 2,
          top: wheelCenter.dy - wheel.size / 2,
          child: wheel,
        ),
      ]),
    );
  }
}

class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner({required this.profile, this.compact = false});
  final ThemeProfile profile;
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 14, vertical: compact ? 3 : 6),
        decoration: BoxDecoration(color: const Color(0xCC111318), borderRadius: BorderRadius.circular(20)),
        child: Text(
          compact
              ? 'Preview: ${profile.name} · Select applies'
              : 'Preview: ${profile.name} (${profile.era}) · Select applies · Menu cancels',
          style: TextStyle(
            fontFamily: 'WheelHumanist',
            fontSize: compact ? 10 : 12.5,
            fontWeight: FontWeight.w600,
            fontVariations: [FontVariation('wght', 600)],
            color: Color(0xFFF2F4F7),
            decoration: TextDecoration.none,
          ),
        ),
      );
}
