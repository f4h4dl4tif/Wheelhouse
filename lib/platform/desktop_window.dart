import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../core/logging.dart';

/// The desktop window is the device itself: borderless, transparent and
/// sized to the real player's physical dimensions. It can also shrink to a
/// floating mini player or go full screen.
class DesktopWindow {
  DesktopWindow._();
  static final DesktopWindow instance = DesktopWindow._();

  static bool get supported => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  static const _channel = MethodChannel('app.wheelhouse/window');

  final ValueNotifier<bool> mini = ValueNotifier(false);
  final ValueNotifier<bool> fullScreen = ValueNotifier(false);
  final _log = AppLog.get('window');

  /// Mini player scale relative to real size.
  static const miniScale = 0.62;

  /// Logical pixels per physical millimetre. Windows defines a logical
  /// pixel as 1/96 inch; macOS asks the display for its real size.
  double _pxPerMm = 96 / 25.4;
  Size? _device;
  Size? _applied;

  /// Size of the device (in logical pixels) for a body of [heightMm] tall
  /// with the given width/height [aspect].
  Size realSize(double heightMm, double aspect) {
    final h = heightMm * _pxPerMm * (mini.value ? miniScale : 1);
    return Size((h * aspect).roundToDouble(), h.roundToDouble());
  }

  Future<void> init() async {
    if (!supported) return;
    await windowManager.ensureInitialized();
    if (Platform.isMacOS) {
      try {
        final ppm = await _channel.invokeMethod<double>('pointsPerMillimeter');
        // Guard against displays that report no or implausible sizes.
        if (ppm != null && ppm > 2 && ppm < 8) _pxPerMm = ppm;
      } catch (e) {
        _log.fine('Screen size unavailable: $e');
      }
    }
    final start = realSize(103.5, 0.597);
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: start,
        center: true,
        title: 'Wheelhouse',
        backgroundColor: const Color(0x00000000),
        titleBarStyle: Platform.isMacOS ? null : TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
      () async {
        if (!Platform.isMacOS) await windowManager.setAsFrameless();
        await windowManager.setBackgroundColor(const Color(0x00000000));
        await windowManager.setResizable(false);
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }

  /// Resizes the window to the device (called whenever the model changes),
  /// keeping the device's top centre where it was.
  Future<void> fitDevice(double heightMm, double aspect) async {
    if (!supported || fullScreen.value) return;
    final size = realSize(heightMm, aspect);
    _device = size;
    if (size == _applied) return;
    _applied = size;
    try {
      final pos = await windowManager.getPosition();
      final old = await windowManager.getSize();
      await windowManager.setMinimumSize(Size.zero);
      await windowManager.setMaximumSize(size);
      await windowManager.setMinimumSize(size);
      await windowManager.setSize(size);
      await windowManager.setPosition(Offset(pos.dx + (old.width - size.width) / 2, pos.dy));
      await refreshShadow();
    } catch (e) {
      _log.warning('Resizing the window failed', e);
    }
  }

  /// The device size most recently fitted.
  Size? get deviceSize => _device;

  Future<void> refreshShadow() async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod<void>('refreshShadow');
    } catch (_) {}
  }

  /// Shows the native Liquid Glass body behind [rect] (macOS), or removes it.
  Future<void> setGlass(Rect? rect, {double radius = 0, bool dark = false}) async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod<void>('setGlass', {
        'enabled': rect != null,
        if (rect != null) ...{
          'x': rect.left,
          'y': rect.top,
          'w': rect.width,
          'h': rect.height,
          'radius': radius,
          'dark': dark,
        },
      });
    } catch (e) {
      _log.fine('Glass unavailable: $e');
    }
  }

  Future<void> toggleFullScreen() async {
    if (!supported) return;
    try {
      if (mini.value) await setMini(false);
      final next = !await windowManager.isFullScreen();
      if (next) {
        await windowManager.setMaximumSize(const Size(100000, 100000));
        await windowManager.setResizable(true);
      }
      fullScreen.value = next;
      await windowManager.setFullScreen(next);
      if (!next) {
        await windowManager.setResizable(false);
        _applied = null; // fit again once the shell lays out
      }
    } catch (e) {
      _log.warning('Full screen toggle failed', e);
    }
  }

  /// Shrinks the device to a floating mini player (optionally on top).
  Future<void> setMini(bool enable, {bool onTop = true}) async {
    if (!supported || enable == mini.value) return;
    try {
      if (enable && await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(false);
        fullScreen.value = false;
      }
      await windowManager.setAlwaysOnTop(enable && onTop);
      _applied = null;
      mini.value = enable; // the shell fits the window to the new scale
    } catch (e) {
      _log.warning('Mini player toggle failed', e);
    }
  }

  Future<void> startDrag() async {
    if (supported && !fullScreen.value) await windowManager.startDragging();
  }
}
