/// The audio engine seam. Implementations know nothing about the library,
/// queue, or themes: they play a short "window" of items (current + a few
/// upcoming, for gapless transitions) and report what happens.
library;

enum EngineProcessing { idle, loading, buffering, ready, completed }

class EngineItem {
  const EngineItem({
    required this.key,
    required this.uri,
    this.title,
    this.artist,
  });

  /// Queue entry key, echoed back in failures.
  final int key;
  final Uri uri;
  final String? title;
  final String? artist;
}

class EngineStatus {
  const EngineStatus({
    required this.playing,
    required this.processing,
    required this.windowIndex,
  });
  final bool playing;
  final EngineProcessing processing;
  final int? windowIndex;

  @override
  bool operator ==(Object other) =>
      other is EngineStatus &&
      other.playing == playing &&
      other.processing == processing &&
      other.windowIndex == windowIndex;

  @override
  int get hashCode => Object.hash(playing, processing, windowIndex);
}

class EngineFailure {
  const EngineFailure({required this.message, this.windowIndex, this.code});
  final String message;
  final int? windowIndex;
  final int? code;
}

/// Ten-band style equaliser control, available where the engine supports it.
abstract interface class EqualizerControl {
  Future<List<EqualizerBand>> bands();
  Future<void> setEnabled(bool enabled);
  Future<void> setGain(int bandIndex, double gainDb);
  ({double min, double max}) get gainRange;
}

class EqualizerBand {
  const EqualizerBand({required this.centerHz, required this.gainDb});
  final double centerHz;
  final double gainDb;
}

enum ReplayGainMode { off, track, album }

abstract interface class AudioEngine {
  /// Short user-facing name ("Universal (FFmpeg)", "System").
  String get name;

  /// Every listed format decodes regardless of OS codecs.
  bool get bundledDecoders;
  bool get supportsCrossfade;
  bool get supportsReplayGain;

  /// Overlap between consecutive tracks; zero means gapless transitions.
  Future<void> setCrossfade(Duration duration);
  Future<void> setReplayGain(ReplayGainMode mode);

  Stream<EngineStatus> get status;
  Stream<Duration> get position;
  Stream<Duration?> get duration;
  Stream<Duration> get buffered;
  Stream<EngineFailure> get failures;

  Duration get currentPosition;
  EngineStatus get currentStatus;

  /// Replaces the window and positions at item 0.
  Future<void> load(List<EngineItem> window, {Duration position = Duration.zero});
  Future<void> append(List<EngineItem> items);

  /// Removes items `[0, count)` (already-finished items).
  Future<void> removeFirst(int count);

  /// Removes every item after the current one.
  Future<void> truncateAfterCurrent();

  Future<void> skipToWindowIndex(int index);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setRepeatOne(bool enabled);

  /// Null when the platform engine has no equaliser.
  EqualizerControl? get equalizer;

  Future<void> dispose();
}
