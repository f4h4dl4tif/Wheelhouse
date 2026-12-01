import 'dart:async';

import 'audio_engine.dart';

/// Picks the engine for an item: index into [RoutingEngine.engines]
/// (0 = the primary engine).
typedef EngineRoute = int Function(Uri uri);

/// Plays one window across several engines.
///
/// The controller sees a single [AudioEngine]. Internally the window is cut
/// into *runs* of consecutive items that share a route; only the run that
/// holds the current item is loaded into its engine (so gapless and
/// crossfade still work inside a run). When a run finishes and more items
/// follow, the next run is loaded into its engine and playback continues,
/// reported to the controller as an ordinary advance of the window index.
///
/// Used on iOS: protected Apple Music songs go to the system music player,
/// synced library songs (`ipod-library://`) to AVPlayer, files to the
/// primary engine. DSP settings (EQ, crossfade, ReplayGain) belong to the
/// primary engine and do not apply to items played elsewhere.
class RoutingEngine implements AudioEngine {
  RoutingEngine({required AudioEngine primary, required this.route, List<AudioEngine Function()> others = const []})
      : _factories = [() => primary, ...others],
        _engines = List<AudioEngine?>.filled(others.length + 1, null) {
    _engines[0] = primary;
    _bind(0);
  }

  final EngineRoute route;
  final List<AudioEngine Function()> _factories;
  final List<AudioEngine?> _engines;
  final List<List<StreamSubscription<Object?>>> _subs = [];

  final _status = StreamController<EngineStatus>.broadcast(sync: true);
  final _position = StreamController<Duration>.broadcast(sync: true);
  final _duration = StreamController<Duration?>.broadcast(sync: true);
  final _buffered = StreamController<Duration>.broadcast(sync: true);
  final _failures = StreamController<EngineFailure>.broadcast(sync: true);

  List<EngineItem> _window = [];
  final List<int> _routes = [];

  /// Engine currently playing, and the window range it holds.
  int _active = 0;
  int _offset = 0;
  int _count = 0;

  bool _wantPlaying = false;
  bool _switching = false;
  double _volume = 1;
  bool _repeatOne = false;
  EngineStatus _last = const EngineStatus(playing: false, processing: EngineProcessing.idle, windowIndex: null);

  AudioEngine get primary => _engines[0]!;
  AudioEngine get _engine => _engines[_active]!;

  /// The engine index that plays [uri] (exposed for tests and diagnostics).
  int routeOf(Uri uri) {
    final r = route(uri);
    return r < 0 || r >= _engines.length ? 0 : r;
  }

  AudioEngine _engineAt(int i) {
    final existing = _engines[i];
    if (existing != null) return existing;
    final e = _factories[i]();
    _engines[i] = e;
    _bind(i);
    unawaited(e.setVolume(_volume));
    unawaited(e.setRepeatOne(_repeatOne));
    return e;
  }

  void _bind(int i) {
    while (_subs.length <= i) {
      _subs.add([]);
    }
    final e = _engines[i]!;
    _subs[i] = [
      e.status.listen((s) => _onStatus(i, s)),
      e.position.listen((p) {
        if (i == _active && !_switching) _position.add(p);
      }),
      e.duration.listen((d) {
        if (i == _active && !_switching) _duration.add(d);
      }),
      e.buffered.listen((b) {
        if (i == _active && !_switching) _buffered.add(b);
      }),
      e.failures.listen((f) {
        if (i != _active) return;
        _failures.add(EngineFailure(
          message: f.message,
          code: f.code,
          windowIndex: f.windowIndex == null ? null : f.windowIndex! + _offset,
        ));
      }),
    ];
  }

  EngineStatus _map(EngineStatus s) => EngineStatus(
        playing: s.playing,
        processing: s.processing,
        windowIndex: s.windowIndex == null ? null : s.windowIndex! + _offset,
      );

  void _emit(EngineStatus s) {
    if (s == _last) return;
    _last = s;
    _status.add(s);
  }

  void _onStatus(int i, EngineStatus s) {
    if (i != _active || _switching) return;
    final finishedRun = s.processing == EngineProcessing.completed &&
        s.windowIndex != null &&
        s.windowIndex == _count - 1 &&
        _offset + _count < _window.length;
    if (finishedRun && !_repeatOne) {
      // Not from inside the engine's own status callback: stopping it there
      // would re-enter it. Ignore its events until the hand-over is done.
      _switching = true;
      final next = _offset + _count;
      scheduleMicrotask(() => unawaited(_loadRun(next, play: _wantPlaying)));
      return;
    }
    _emit(_map(s));
  }

  /// Number of consecutive items from [start] with the same route.
  int _runLength(int start) {
    var n = 1;
    while (start + n < _window.length && _routes[start + n] == _routes[start]) {
      n++;
    }
    return n;
  }

  Future<void> _loadRun(int start, {required bool play, Duration position = Duration.zero}) async {
    _switching = true;
    try {
      final next = _routes[start];
      if (next != _active) {
        await _engine.stop();
      }
      _active = next;
      _offset = start;
      _count = _runLength(start);
      final engine = _engineAt(next);
      // Copy first: the announcement below makes the controller drop the
      // finished items (removeFirst) while this load is in flight.
      final items = _window.sublist(start, start + _count);
      // Announce the new current item before loading, like a gapless advance.
      _emit(EngineStatus(playing: play, processing: EngineProcessing.loading, windowIndex: start));
      await engine.load(items, position: position);
      if (play) await engine.play();
    } finally {
      _switching = false;
    }
    _emit(_map(_engine.currentStatus));
  }

  // ------------------------------------------------------------ engine API

  @override
  String get name => primary.name;
  @override
  bool get bundledDecoders => primary.bundledDecoders;
  @override
  bool get supportsCrossfade => primary.supportsCrossfade;
  @override
  bool get supportsReplayGain => primary.supportsReplayGain;
  @override
  Future<void> setCrossfade(Duration duration) => primary.setCrossfade(duration);
  @override
  Future<void> setReplayGain(ReplayGainMode mode) => primary.setReplayGain(mode);
  @override
  EqualizerControl? get equalizer => primary.equalizer;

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
  Duration get currentPosition => _engine.currentPosition;
  @override
  EngineStatus get currentStatus => _last;

  @override
  Future<void> load(List<EngineItem> window, {Duration position = Duration.zero}) async {
    _window = List.of(window);
    _routes
      ..clear()
      ..addAll(window.map((w) => routeOf(w.uri)));
    if (_window.isEmpty) {
      _count = 0;
      _offset = 0;
      await _engine.load(const []);
      return;
    }
    await _loadRun(0, play: false, position: position);
  }

  @override
  Future<void> append(List<EngineItem> items) async {
    if (items.isEmpty) return;
    final runReachesEnd = _offset + _count == _window.length;
    final start = _window.length;
    _window.addAll(items);
    _routes.addAll(items.map((w) => routeOf(w.uri)));
    if (!runReachesEnd || _window.length == items.length) return;
    var n = 0;
    while (start + n < _window.length && _routes[start + n] == _active) {
      n++;
    }
    if (n > 0) {
      await _engine.append(_window.sublist(start, start + n));
      _count += n;
    }
  }

  @override
  Future<void> removeFirst(int count) async {
    if (count <= 0) return;
    count = count.clamp(0, _window.length);
    final inEngine = (count - _offset).clamp(0, _count);
    _window.removeRange(0, count);
    _routes.removeRange(0, count);
    if (inEngine > 0) {
      await _engine.removeFirst(inEngine);
      _count -= inEngine;
      _offset = 0;
    } else {
      _offset -= count;
    }
    _last = _map(_engine.currentStatus);
  }

  @override
  Future<void> truncateAfterCurrent() async {
    final local = _engine.currentStatus.windowIndex ?? 0;
    final current = _offset + local;
    if (current + 1 < _window.length) {
      _window.removeRange(current + 1, _window.length);
      _routes.removeRange(current + 1, _routes.length);
    }
    await _engine.truncateAfterCurrent();
    _count = local + 1;
  }

  @override
  Future<void> skipToWindowIndex(int index) async {
    if (index < 0 || index >= _window.length) return;
    if (index >= _offset && index < _offset + _count) {
      await _engine.skipToWindowIndex(index - _offset);
      return;
    }
    await _loadRun(index, play: _wantPlaying);
  }

  @override
  Future<void> play() async {
    _wantPlaying = true;
    await _engine.play();
  }

  @override
  Future<void> pause() async {
    _wantPlaying = false;
    await _engine.pause();
  }

  @override
  Future<void> stop() async {
    _wantPlaying = false;
    await _engine.stop();
  }

  @override
  Future<void> seek(Duration position) => _engine.seek(position);

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    for (final e in _engines) {
      await e?.setVolume(volume);
    }
  }

  @override
  Future<void> setRepeatOne(bool enabled) async {
    _repeatOne = enabled;
    for (final e in _engines) {
      await e?.setRepeatOne(enabled);
    }
  }

  @override
  Future<void> dispose() async {
    for (final list in _subs) {
      for (final s in list) {
        await s.cancel();
      }
    }
    for (final e in _engines) {
      await e?.dispose();
    }
    await _status.close();
    await _position.close();
    await _duration.close();
    await _buffered.close();
    await _failures.close();
  }
}
