import '../data/models/app_settings.dart';
import '../data/models/library_models.dart';

/// What the UI and OS media sessions render. Rebuilt on track, queue, mode or
/// play-state changes (not on every position tick — see [PositionState]).
class PlaybackState {
  const PlaybackState({
    this.track,
    this.queueIndex = 0,
    this.queueLength = 0,
    this.playing = false,
    this.buffering = false,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
    this.volume = 1.0,
    this.hasNext = false,
    this.hasPrevious = false,
    this.scanning = 0,
    this.message,
    this.queueVersion = 0,
  });

  final Track? track;
  final int queueIndex;
  final int queueLength;
  final bool playing;
  final bool buffering;
  final bool shuffle;
  final RepeatMode repeat;
  final double volume;
  final bool hasNext;
  final bool hasPrevious;

  /// -1 rewinding, 0 normal, 1 fast-forwarding (wheel/button hold).
  final int scanning;

  /// Transient user-facing notice (e.g. "Can't play …").
  final String? message;

  /// Increments whenever queue contents change.
  final int queueVersion;

  bool get hasTrack => track != null;

  PlaybackState copyWith({
    Track? track,
    bool clearTrack = false,
    int? queueIndex,
    int? queueLength,
    bool? playing,
    bool? buffering,
    bool? shuffle,
    RepeatMode? repeat,
    double? volume,
    bool? hasNext,
    bool? hasPrevious,
    int? scanning,
    String? message,
    bool clearMessage = false,
    int? queueVersion,
  }) =>
      PlaybackState(
        track: clearTrack ? null : (track ?? this.track),
        queueIndex: queueIndex ?? this.queueIndex,
        queueLength: queueLength ?? this.queueLength,
        playing: playing ?? this.playing,
        buffering: buffering ?? this.buffering,
        shuffle: shuffle ?? this.shuffle,
        repeat: repeat ?? this.repeat,
        volume: volume ?? this.volume,
        hasNext: hasNext ?? this.hasNext,
        hasPrevious: hasPrevious ?? this.hasPrevious,
        scanning: scanning ?? this.scanning,
        message: clearMessage ? null : (message ?? this.message),
        queueVersion: queueVersion ?? this.queueVersion,
      );
}

class PositionState {
  const PositionState({
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffered = Duration.zero,
  });
  final Duration position;
  final Duration duration;
  final Duration buffered;

  double get fraction {
    final d = duration.inMilliseconds;
    if (d <= 0) return 0;
    return (position.inMilliseconds / d).clamp(0.0, 1.0);
  }
}
