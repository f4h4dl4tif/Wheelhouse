import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../app/services.dart';
import '../navigation/screens.dart';
import '../navigation/wheel_input.dart';
import '../platform/desktop_window.dart';
import 'shell/device_shell.dart';

/// Development aid: renders the app's own frames to PNG files so the UI can
/// be verified without screen-capture permissions. Inactive unless built
/// with `--dart-define=WH_SNAPSHOT_DIR=/path` (never in release builds).
///
/// Optional defines:
/// * WH_SNAPSHOT_THEMES=gen1,gen5,... (default: all)
/// * WH_SNAPSHOT_SCRIPT=select,scroll:2,select  (inputs before each capture)
/// * WH_SNAPSHOT_EXIT=1 (quit when done)
class DebugSnapshot {
  static const dir = String.fromEnvironment('WH_SNAPSHOT_DIR');
  static const themes = String.fromEnvironment('WH_SNAPSHOT_THEMES');
  static const script = String.fromEnvironment('WH_SNAPSHOT_SCRIPT');
  static const quit = String.fromEnvironment('WH_SNAPSHOT_EXIT');

  static bool get enabled => !kReleaseMode && dir.isNotEmpty;

  static Future<void> run({
    required GlobalKey boundaryKey,
    required GlobalKey<DeviceShellState> shellKey,
    required AppServices services,
  }) async {
    if (!enabled) return;
    await Directory(dir).create(recursive: true);
    await Future<void>.delayed(const Duration(seconds: 3));
    // Wait for the shell to mount (window creation can lag on first launch)
    // and for the launch scan to settle, so scripted input lands reliably.
    for (var i = 0; i < 100 && (shellKey.currentState == null || services.scanner.isRunning); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    debugPrint('snapshot: shell ready=${shellKey.currentState != null}');
    final ids = themes.isEmpty
        ? ['gen1', 'gen2', 'gen3', 'gen4', 'gen5', 'gen6', 'gen7', 'modern']
        : themes.split(',');
    for (final id in ids) {
      services.settings.update((s) => s.copyWith(themeId: id, themeVariant: 0));
      await Future<void>.delayed(const Duration(milliseconds: 900));
      final steps = script.isEmpty ? <String>[] : script.split(',');
      var n = 0;
      await _capture(boundaryKey, '$id-${n++}');
      for (final step in steps) {
        final shell = shellKey.currentState;
        if (shell == null) break;
        if (step.startsWith('wait:')) {
          await Future<void>.delayed(Duration(milliseconds: int.parse(step.substring(5))));
          continue;
        }
        if (step == 'mini' || step == 'unmini') {
          await DesktopWindow.instance.setMini(step == 'mini');
          debugPrint('snapshot: mini=${DesktopWindow.instance.mini.value}');
          await Future<void>.delayed(const Duration(milliseconds: 900));
          continue;
        }
        if (step == 'snap') {
          await Future<void>.delayed(const Duration(milliseconds: 700));
          await _capture(boundaryKey, '$id-${n++}');
          continue;
        }
        if (step.startsWith('goto:')) {
          // Moves the selection to the row with this label, then selects it.
          final top = shell.navigator.top;
          final label = step.substring(5);
          if (top is ListScreen) {
            var found = -1;
            for (var i = 0; i < top.source.count; i++) {
              if (top.source.rowAt(i)?.label == label) found = i;
            }
            debugPrint('snapshot: goto "$label" on "${top.title}" -> $found');
            if (found >= 0) {
              shell.input(ScrollInput(found - top.selected));
              await Future<void>.delayed(const Duration(milliseconds: 300));
              shell.input(const SelectInput());
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 450));
          continue;
        }
        debugPrint('snapshot: step $step on "${shell.navigator.top.title}"');
        shell.input(_parse(step));
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await _capture(boundaryKey, '$id-${n++}');
      // Return to the main menu for the next theme.
      shellKey.currentState?.input(const MenuHoldInput());
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (quit == '1') exit(0);
  }

  static WheelInput _parse(String step) {
    final parts = step.split(':');
    return switch (parts[0]) {
      'select' => const SelectInput(),
      'hold' => const SelectHoldInput(),
      'menu' => const MenuInput(),
      'root' => const MenuHoldInput(),
      'play' => const PlayPauseInput(),
      'next' => const NextInput(),
      'prev' => const PreviousInput(),
      'scroll' => ScrollInput(int.parse(parts[1])),
      'type' => CharacterInput(parts[1]),
      _ => const SelectInput(),
    };
  }

  static Future<void> _capture(GlobalKey key, String name) async {
    final boundary = key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (bytes == null) return;
    await File('$dir/$name.png').writeAsBytes(bytes.buffer.asUint8List());
    debugPrint('snapshot: $dir/$name.png');
  }
}
