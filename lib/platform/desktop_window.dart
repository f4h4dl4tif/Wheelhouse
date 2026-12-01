import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import '../core/logging.dart';

/// Desktop window modes: normal, full screen, and the compact floating
/// player (a small always-on-top window showing just the device).
class DesktopWindow {
  DesktopWindow._();
  static final DesktopWindow instance = DesktopWindow._();

  static bool get supported => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  final ValueNotifier<bool> mini = ValueNotifier(false);
  final ValueNotifier<bool> fullScreen = ValueNotifier(false);
  Size? _restoreSize;
  Offset? _restorePosition;
  final _log = AppLog.get('window');

  static const normalSize = Size(460, 760);
  static const miniSize = Size(230, 380);

  Future<void> init() async {
    if (!supported) return;
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: normalSize,
        minimumSize: Size(220, 360),
        center: true,
        title: 'Wheelhouse',
        titleBarStyle: TitleBarStyle.normal,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }

  Future<void> toggleFullScreen() async {
    if (!supported) return;
    try {
      if (mini.value) await setMini(false);
      final next = !await windowManager.isFullScreen();
      await windowManager.setFullScreen(next);
      fullScreen.value = next;
    } catch (e) {
      _log.warning('Full screen toggle failed', e);
    }
  }

  /// Shrinks the window to a floating mini player (optionally on top).
  Future<void> setMini(bool enable, {bool onTop = true}) async {
    if (!supported || enable == mini.value) return;
    try {
      if (enable) {
        if (await windowManager.isFullScreen()) await windowManager.setFullScreen(false);
        _restoreSize = await windowManager.getSize();
        _restorePosition = await windowManager.getPosition();
        await windowManager.setMinimumSize(const Size(160, 260));
        await windowManager.setSize(miniSize, animate: true);
        await windowManager.setAlwaysOnTop(onTop);
        await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
      } else {
        await windowManager.setAlwaysOnTop(false);
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
        await windowManager.setMinimumSize(const Size(220, 360));
        await windowManager.setSize(_restoreSize ?? normalSize, animate: true);
        if (_restorePosition != null) await windowManager.setPosition(_restorePosition!);
      }
      mini.value = enable;
    } catch (e) {
      _log.warning('Mini player toggle failed', e);
    }
  }

  Future<void> startDrag() async {
    if (supported) await windowManager.startDragging();
  }
}
