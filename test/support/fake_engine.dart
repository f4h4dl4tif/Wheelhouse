import 'dart:async';

import 'package:wheelhouse/playback/audio_engine.dart';

/// Scriptable in-memory [AudioEngine] for controller tests.
class FakeEngine implements AudioEngine {
  final _status = StreamController<EngineStatus>.broadcast(sync: true);
  final _position = StreamController<Duration>.broadcast(sync: true);
  final _duration = StreamController<Duration?>.broadcast(sync: true);
  final _buffered = StreamController<Duration>.broadcast(sync: true);
  final _failures = StreamController<EngineFailure>.broadcast(sync: true);

  List<EngineItem> window = [];
  int index = 0;
  bool playing = false;
  EngineProcessing processing = EngineProcessing.idle;
  Duration pos = Duration.zero;
  double volume = 1;
  bool repeatOne = false;
  final List<String> calls = [];

  /// Keys whose load should fail (simulates an unsupported codec).
  final Set<String> failingUris = {};

  /// Reports a skip a moment later, like real players (the report then
  /// carries the state at that moment, not at the time of the skip).
  bool lateSkipReports = false;

  void _emit() => _status.add(currentStatus);

  // ------------------------------------------------------- test drivers

  /// Simulates a gapless transition to the next window item.
  void autoAdvance() {
    index++;
    pos = Duration.zero;
    _emit();
  }

  void finishLast() {
    processing = EngineProcessing.completed;
    _emit();
  }

  void tick(Duration p) {
    pos = p;
    _position.add(p);
  }

  void reportDuration(Duration d) => _duration.add(d);

  // ------------------------------------------------------------ engine

  Duration crossfade = Duration.zero;
  ReplayGainMode replayGain = ReplayGainMode.off;
  bool disposed = false;

  @override
  String get name => 'Fake';
  @override
  bool get bundledDecoders => true;
  @override
  bool get supportsCrossfade => true;
  @override
  bool get supportsReplayGain => true;
  @override
  Future<void> setCrossfade(Duration d) async => crossfade = d;
  @override
  Future<void> setReplayGain(ReplayGainMode m) async => replayGain = m;

  @override
  Stream<EngineStatus> get status => _status.stream;
  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration?> get duration => _duration.stream;
  @override
  Stream<Duration> get buffered => _buffered.stream;
  @override
  Stream<EngineFailure> get failures => _failures.stream;
  @override
  Duration get currentPosition => pos;
  @override
  EngineStatus get currentStatus =>
      EngineStatus(playing: playing, processing: processing, windowIndex: window.isEmpty ? null : index);

  @override
  Future<void> load(List<EngineItem> w, {Duration position = Duration.zero}) async {
    calls.add('load:${w.map((e) => e.title).join(',')}');
    window = List.of(w);
    index = 0;
    pos = position;
    processing = EngineProcessing.ready;
    _emit();
    if (w.isNotEmpty && failingUris.contains(w.first.uri.toString())) {
      _failures.add(const EngineFailure(message: 'unsupported', windowIndex: 0));
    }
  }

  @override
  Future<void> append(List<EngineItem> items) async {
    calls.add('append:${items.map((e) => e.title).join(',')}');
    window.addAll(items);
  }

  @override
  Future<void> removeFirst(int count) async {
    calls.add('removeFirst:$count');
    window.removeRange(0, count);
    index -= count;
    _emit();
  }

  @override
  Future<void> truncateAfterCurrent() async {
    calls.add('truncate');
    window.removeRange(index + 1, window.length);
  }

  @override
  Future<void> skipToWindowIndex(int i) async {
    calls.add('skip:$i');
    index = i;
    pos = Duration.zero;
    if (lateSkipReports) {
      Timer.run(_emit);
    } else {
      _emit();
    }
  }

  @override
  Future<void> play() async {
    playing = true;
    if (processing == EngineProcessing.completed) processing = EngineProcessing.ready;
    _emit();
  }

  @override
  Future<void> pause() async {
    playing = false;
    _emit();
  }

  @override
  Future<void> stop() async {
    playing = false;
    processing = EngineProcessing.idle;
    window = [];
    _emit();
  }

  @override
  Future<void> seek(Duration p) async => pos = p;
  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<void> setRepeatOne(bool enabled) async => repeatOne = enabled;
  @override
  EqualizerControl? get equalizer => null;
  @override
  Future<void> dispose() async {
    disposed = true;
    await _status.close();
    await _position.close();
    await _duration.close();
    await _buffered.close();
    await _failures.close();
  }
}
