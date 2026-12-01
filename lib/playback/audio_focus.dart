import 'dart:async';

import 'package:audio_session/audio_session.dart';

import '../core/logging.dart';

/// Kinds of interruption, independent of the audio_session plugin so the
/// policy below can be unit-tested.
enum FocusInterruption { pause, duck, unknown }

class FocusEvent {
  const FocusEvent({required this.begin, required this.kind});
  final bool begin;
  final FocusInterruption kind;
}

/// What [AudioFocus] needs from playback.
abstract interface class FocusTarget {
  bool get isPlaying;
  Future<void> pauseForFocus();
  Future<void> resumeAfterFocus();
  Future<void> setDucked(bool ducked);
}

/// Engine-independent audio-focus policy:
/// * calls, alarms, other apps → pause, and resume afterwards only if we
///   were playing and the system says resuming is appropriate;
/// * navigation prompts and notifications → duck to 30% volume;
/// * headphones unplugged / Bluetooth lost → pause, never auto-resume.
class AudioFocus {
  AudioFocus({
    required Stream<FocusEvent> interruptions,
    required Stream<void> becomingNoisy,
    required this.activate,
  }) {
    _subs.add(interruptions.listen(_onInterruption));
    _subs.add(becomingNoisy.listen((_) {
      _resumeAfter = false;
      final t = target;
      if (t != null && t.isPlaying) unawaited(t.pauseForFocus());
    }));
  }

  /// Requests focus / activates the session before playback starts.
  final Future<bool> Function() activate;
  FocusTarget? target;
  final List<StreamSubscription<Object?>> _subs = [];
  bool _resumeAfter = false;
  final _log = AppLog.get('focus');

  /// Wires the real audio_session plugin.
  static Future<AudioFocus> forSession() async {
    final session = await AudioSession.instance;
    return AudioFocus(
      interruptions: session.interruptionEventStream.map((e) => FocusEvent(
            begin: e.begin,
            kind: switch (e.type) {
              AudioInterruptionType.duck => FocusInterruption.duck,
              AudioInterruptionType.pause => FocusInterruption.pause,
              AudioInterruptionType.unknown => FocusInterruption.unknown,
            },
          )),
      becomingNoisy: session.becomingNoisyEventStream,
      activate: () => session.setActive(true),
    );
  }

  void _onInterruption(FocusEvent e) {
    final t = target;
    if (t == null) return;
    if (e.begin) {
      switch (e.kind) {
        case FocusInterruption.duck:
          unawaited(t.setDucked(true));
        case FocusInterruption.pause || FocusInterruption.unknown:
          if (t.isPlaying) {
            // Only "pause" interruptions are expected to end with a resume.
            _resumeAfter = e.kind == FocusInterruption.pause;
            unawaited(t.pauseForFocus());
          }
      }
    } else {
      switch (e.kind) {
        case FocusInterruption.duck:
          unawaited(t.setDucked(false));
        case FocusInterruption.pause:
          if (_resumeAfter) unawaited(t.resumeAfterFocus());
          _resumeAfter = false;
        case FocusInterruption.unknown:
          _resumeAfter = false;
      }
    }
    _log.fine('interruption ${e.begin ? 'began' : 'ended'}: ${e.kind.name}');
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
  }
}
