import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../core/logging.dart';

/// Detent clicks and haptics for the virtual wheel.
///
/// The click uses its own tiny player that never activates or interrupts the
/// app's audio session, so clicking never pauses music or steals focus.
class WheelFeedback {
  WheelFeedback({required this.haptics, required this.sound, required this.volume});

  bool Function() haptics;
  bool Function() sound;
  double Function() volume;

  AudioPlayer? _player;
  bool _ready = false;
  DateTime _lastClick = DateTime.fromMillisecondsSinceEpoch(0);
  final _log = AppLog.get('feedback');

  static bool get _hasHaptics => Platform.isIOS || Platform.isAndroid;

  Future<void> init() async {
    try {
      final player = AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
        androidApplyAudioAttributes: false,
      );
      await player.setAsset('assets/sounds/click.wav');
      _player = player;
      _ready = true;
    } catch (e) {
      _log.info('Click sound unavailable: $e');
    }
  }

  /// One wheel detent.
  void detent() {
    if (_hasHaptics && haptics()) unawaited(HapticFeedback.selectionClick());
    if (!sound() || !_ready) return;
    final now = DateTime.now();
    // Cap at ~45 clicks/s: faster spins blend into a texture, like hardware.
    if (now.difference(_lastClick).inMilliseconds < 22) return;
    _lastClick = now;
    final p = _player!;
    unawaited(() async {
      try {
        await p.setVolume(volume());
        await p.seek(Duration.zero);
        unawaited(p.play());
      } catch (_) {
        // Ignore transient player errors; clicks are best-effort.
      }
    }());
  }

  /// A button press (centre/menu/transport).
  void press() {
    if (_hasHaptics && haptics()) unawaited(HapticFeedback.lightImpact());
  }

  Future<void> dispose() async => _player?.dispose();
}
