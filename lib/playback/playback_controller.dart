import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/logging.dart';
import '../data/models/app_settings.dart';
import '../data/models/library_models.dart';
import '../data/queries.dart';
import '../data/repositories/library_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/user_data_repository.dart';
import 'audio_engine.dart';
import 'audio_focus.dart';
import 'play_queue.dart';
import 'playback_state.dart';

/// Orchestrates playback: queue, engine window, play statistics, failure
/// recovery and resume. It is created once at startup and outlives every
/// screen and theme — switching themes never touches it.
class PlaybackController implements FocusTarget {
  PlaybackController({
    required this._engine,
    required this.library,
    required this.userData,
    required this.settings,
    PlayQueue? queue,
    bool Function(Track track)? isPlayable,
    this.lookahead = 2,
  })  : queue = queue ?? PlayQueue(),
        _isPlayable = isPlayable ?? _defaultPlayable;

  AudioEngine _engine;

  /// The active engine. Can be swapped at runtime with [replaceEngine].
  AudioEngine get engine => _engine;

  /// Called before playback starts (audio focus / session activation).
  Future<bool> Function()? beforePlay;
  bool _ducked = false;
  final LibraryRepository library;
  final UserDataRepository userData;
  final SettingsRepository settings;
  final PlayQueue queue;
  final int lookahead;
  final bool Function(Track) _isPlayable;

  final _log = AppLog.get('playback');
  final ValueNotifier<PlaybackState> state = ValueNotifier(const PlaybackState());
  final ValueNotifier<PositionState> position = ValueNotifier(const PositionState());
  final List<StreamSubscription<Object?>> _subs = [];

  /// Entries currently loaded in the engine; index 0 is the current entry.
  List<QueueEntry> _window = [];
  final Map<int, Track> _tracks = {};
  int _loadGeneration = 0;
  bool _loading = false;

  // Listening statistics for the current entry.
  int _listenedMs = 0;
  Duration _lastPosition = Duration.zero;
  bool _countedCurrent = false;

  Timer? _persistTimer;
  Timer? _messageTimer;
  Timer? _scanTimer;
  bool _queueDirty = false;

  static bool _defaultPlayable(Track t) {
    if (t.source != TrackSource.file) return true;
    final path = t.path;
    return path != null && File(path).existsSync();
  }

  RepeatMode get repeat => state.value.repeat;

  // ------------------------------------------------------------- lifecycle

  Future<void> init({required AppSettings initial}) async {
    state.value = state.value.copyWith(
      shuffle: initial.shuffle,
      repeat: initial.repeat,
      volume: initial.volume,
    );
    await _bindEngine();

    if (initial.resumePlayback) {
      // Never let a song that will not load (for example a protected
      // Apple Music download) hold up startup: the UI must appear.
      try {
        await _restore().timeout(const Duration(seconds: 4));
      } catch (e, s) {
        _log.warning('Could not restore the last session', e, s);
      }
    }
    _persistTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (state.value.playing) unawaited(persist());
    });
  }

  Future<void> _bindEngine() async {
    await engine.setVolume(_effectiveVolume(state.value.volume));
    await engine.setRepeatOne(state.value.repeat == RepeatMode.one);
    _subs.add(engine.status.listen(_onEngineStatus));
    _subs.add(engine.position.listen(_onPosition));
    _subs.add(engine.duration.listen(_onDuration));
    _subs.add(engine.buffered.listen((b) {
      position.value = PositionState(position: position.value.position, duration: position.value.duration, buffered: b);
    }));
    _subs.add(engine.failures.listen(_onFailure));
  }

  /// Hot-swaps the audio engine, keeping the queue, the current track and
  /// its position (used when the user changes Settings › Playback › Engine).
  Future<void> replaceEngine(AudioEngine next) async {
    final wasPlaying = state.value.playing;
    final at = engine.currentPosition;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    _lastEngineStatus = null;
    final old = _engine;
    _engine = next;
    _window = [];
    await old.stop();
    await old.dispose();
    await _bindEngine();
    if (!queue.isEmpty) await _loadCurrent(play: wasPlaying, position: at);
  }

  double _effectiveVolume(double v) => _ducked ? v * 0.3 : v;

  Future<void> _startEngine() async {
    try {
      await beforePlay?.call();
    } catch (e) {
      _log.warning('Audio focus request failed', e);
    }
    await engine.play();
  }

  // ------------------------------------------------------------ focus

  @override
  bool get isPlaying => state.value.playing;
  @override
  Future<void> pauseForFocus() => pause();
  @override
  Future<void> resumeAfterFocus() => play();
  @override
  Future<void> setDucked(bool ducked) async {
    _ducked = ducked;
    await engine.setVolume(_effectiveVolume(state.value.volume));
  }

  Future<void> dispose() async {
    _persistTimer?.cancel();
    _messageTimer?.cancel();
    _scanTimer?.cancel();
    await persist();
    for (final s in _subs) {
      await s.cancel();
    }
    await engine.dispose();
  }

  // -------------------------------------------------------------- commands

  /// Plays any library list starting at [startIndex]. Shuffling without a
  /// [startIndex] starts on a random song.
  Future<void> playQuery(TrackListQuery query, {int? startIndex, bool? shuffle}) async {
    final ids = await library.ids(query);
    await playIds(ids, startIndex: startIndex, shuffle: shuffle);
  }

  Future<void> playIds(List<int> ids, {int? startIndex, bool? shuffle}) async {
    if (ids.isEmpty) return;
    final shuffled = shuffle ?? state.value.shuffle;
    await _finishCurrent(skipped: true);
    queue.load(ids, startIndex: startIndex, shuffle: shuffled);
    if (shuffle != null && shuffle != state.value.shuffle) {
      state.value = state.value.copyWith(shuffle: shuffle);
    }
    _queueDirty = true;
    await _loadCurrent(play: true);
  }

  /// "Shuffle Songs": every visible track, shuffled.
  Future<void> shuffleAll() async {
    final ids = await library.ids(const AllSongsQuery());
    if (ids.isEmpty) return;
    await playIds(ids, shuffle: true);
  }

  Future<void> play() async {
    if (queue.isEmpty) return;
    if (_window.isEmpty) {
      await _loadCurrent(play: true);
      return;
    }
    if (engine.currentStatus.processing == EngineProcessing.completed) {
      await engine.seek(Duration.zero);
    }
    await _startEngine();
  }

  Future<void> pause() async {
    await engine.pause();
    await persist();
  }

  Future<void> togglePlayPause() => state.value.playing ? pause() : play();

  Future<void> next() => _serial(_next);

  Future<void> _next() async {
    if (queue.isEmpty) return;
    final upcoming = queue.upcoming(1, repeat == RepeatMode.one ? RepeatMode.off : repeat);
    if (upcoming.isEmpty) {
      // End of queue: stop like the classics do, ready to replay.
      await _finishCurrent(skipped: true);
      await engine.pause();
      await engine.seek(Duration.zero);
      return;
    }
    await _finishCurrent(skipped: true);
    if (_window.length > 1 && identical(_window[1], upcoming.first)) {
      // Gapless path. Follow the skip here rather than waiting for the
      // engine to report it: real engines report late, and a second press
      // arriving before that report would skip to the same song again.
      final target = _window[1];
      await engine.skipToWindowIndex(1);
      await _advanceTo(target);
    } else {
      queue.advance(repeat == RepeatMode.one ? RepeatMode.off : repeat);
      await _loadCurrent(play: true);
    }
  }

  /// Classic behaviour: restart the track if more than 3 s in, else go back.
  Future<void> previous() => _serial(_previous);

  Future<void> _previous() async {
    if (queue.isEmpty) return;
    if (engine.currentPosition > const Duration(seconds: 3) ||
        !queue.hasPrevious(repeat == RepeatMode.one ? RepeatMode.off : repeat)) {
      await engine.seek(Duration.zero);
      _resetListenStats(Duration.zero);
      return;
    }
    await _finishCurrent(skipped: true);
    queue.previous(repeat == RepeatMode.one ? RepeatMode.off : repeat);
    await _loadCurrent(play: true);
  }

  Future<void> seek(Duration to) async {
    final d = position.value.duration;
    final clamped = to < Duration.zero ? Duration.zero : (d > Duration.zero && to > d ? d : to);
    _lastPosition = clamped;
    position.value = PositionState(position: clamped, duration: d, buffered: position.value.buffered);
    await engine.seek(clamped);
  }

  Future<void> seekRelative(Duration delta) => seek(engine.currentPosition + delta);

  /// Fast-forward / rewind while a button is held (accelerates over time).
  void startScanning({required bool forward}) {
    _scanTimer?.cancel();
    var ticks = 0;
    state.value = state.value.copyWith(scanning: forward ? 1 : -1);
    _scanTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      ticks++;
      final step = Duration(milliseconds: ticks < 15 ? 600 : (ticks < 40 ? 1500 : 4000));
      unawaited(seekRelative(forward ? step : -step));
    });
  }

  void stopScanning() {
    _scanTimer?.cancel();
    _scanTimer = null;
    if (state.value.scanning != 0) state.value = state.value.copyWith(scanning: 0);
  }

  Future<void> jumpTo(int playIndex) async {
    if (playIndex < 0 || playIndex >= queue.length) return;
    await _finishCurrent(skipped: true);
    queue.jumpTo(playIndex);
    await _loadCurrent(play: true);
  }

  Future<void> setVolume(double v) async {
    final volume = v.clamp(0.0, 1.0);
    state.value = state.value.copyWith(volume: volume);
    await engine.setVolume(_effectiveVolume(volume));
  }

  Future<void> setShuffle(bool on) async {
    queue.setShuffle(on);
    state.value = state.value.copyWith(shuffle: on);
    _queueDirty = true;
    await _resyncUpcoming();
  }

  Future<void> setRepeat(RepeatMode mode) async {
    state.value = state.value.copyWith(repeat: mode);
    await engine.setRepeatOne(mode == RepeatMode.one);
    await _resyncUpcoming();
  }

  Future<void> cycleRepeat() => setRepeat(switch (repeat) {
        RepeatMode.off => RepeatMode.all,
        RepeatMode.all => RepeatMode.one,
        RepeatMode.one => RepeatMode.off,
      });

  /// Inserts tracks to play right after the current one.
  Future<void> playNext(List<int> ids) async {
    if (ids.isEmpty) return;
    final wasEmpty = queue.isEmpty;
    queue.playNext(ids);
    _queueDirty = true;
    if (wasEmpty) {
      await _loadCurrent(play: true);
    } else {
      await _resyncUpcoming();
    }
  }

  Future<void> addToQueue(List<int> ids) async {
    if (ids.isEmpty) return;
    final wasEmpty = queue.isEmpty;
    queue.append(ids);
    _queueDirty = true;
    if (wasEmpty) {
      await _loadCurrent(play: true);
    } else {
      await _resyncUpcoming();
    }
  }

  Future<void> removeFromQueue(int playIndex) async {
    if (playIndex == queue.position) {
      queue.removeAt(playIndex);
      _queueDirty = true;
      await _loadCurrent(play: state.value.playing);
    } else {
      queue.removeAt(playIndex);
      _queueDirty = true;
      await _resyncUpcoming();
    }
  }

  Future<List<Track>> queueTracks() => library.tracksByIds(queue.playOrderIds);

  Future<void> setRating(int stars) async {
    final t = state.value.track;
    if (t == null) return;
    await userData.setRating(t.id, stars);
    _updateTrack(t.copyWith(rating: stars));
  }

  Future<void> toggleFavorite() async {
    final t = state.value.track;
    if (t == null) return;
    final fav = await userData.toggleFavorite(t.id);
    _updateTrack(t.copyWith(isFavorite: fav));
  }

  void _updateTrack(Track t) {
    _tracks[t.id] = t;
    if (state.value.track?.id == t.id) state.value = state.value.copyWith(track: t);
  }

  // ---------------------------------------------------------- engine window

  Future<Track?> _trackFor(int id) async {
    final cached = _tracks[id];
    if (cached != null) return cached;
    final t = await library.track(id);
    if (t != null) {
      if (_tracks.length > 64) _tracks.remove(_tracks.keys.first);
      _tracks[id] = t;
    }
    return t;
  }

  EngineItem _item(QueueEntry e, Track t) => EngineItem(
        key: e.key,
        uri: t.source == TrackSource.file ? Uri.file(t.path ?? t.uri) : Uri.parse(t.uri),
        title: t.title,
        artist: t.artist,
      );

  /// Loads the current entry (+ lookahead) into the engine, skipping
  /// entries whose files are gone.
  Future<void> _loadCurrent({required bool play, Duration position = Duration.zero}) async {
    final generation = ++_loadGeneration;
    _loading = true;
    try {
      while (!queue.isEmpty) {
        final entry = queue.current!;
        final track = await _trackFor(entry.trackId);
        if (generation != _loadGeneration) return;
        if (track == null || !track.isAvailable || !_isPlayable(track)) {
          await _dropUnplayable(entry.trackId, track, 'missing');
          continue;
        }
        final upcoming = await _playableUpcoming();
        if (generation != _loadGeneration) return;
        _window = [entry, ...upcoming.map((u) => u.$1)];
        _resetListenStats(position);
        this.position.value = PositionState(position: position, duration: track.duration);
        _publish(track: track);
        await engine.load([_item(entry, track), for (final u in upcoming) _item(u.$1, u.$2)], position: position);
        if (generation != _loadGeneration) return;
        if (play) await _startEngine();
        _schedulePersist();
        return;
      }
      // Queue exhausted.
      _window = [];
      await engine.stop();
      state.value = state.value.copyWith(clearTrack: true, playing: false, queueLength: 0, queueIndex: 0);
      this.position.value = const PositionState();
    } finally {
      if (generation == _loadGeneration) _loading = false;
    }
  }

  Future<List<(QueueEntry, Track)>> _playableUpcoming() async {
    final out = <(QueueEntry, Track)>[];
    for (final e in queue.upcoming(lookahead, repeat == RepeatMode.one ? RepeatMode.all : repeat)) {
      final t = await _trackFor(e.trackId);
      if (t != null && t.isAvailable && _isPlayable(t)) out.add((e, t));
    }
    return out;
  }

  /// Rebuilds the engine's upcoming items after queue/mode changes without
  /// interrupting the current track.
  Future<void> _resyncUpcoming() async {
    if (_window.isEmpty || _loading) {
      _publish();
      return;
    }
    final upcoming = await _playableUpcoming();
    final current = _window.first;
    final sameAsBefore = upcoming.length == _window.length - 1 &&
        Iterable<int>.generate(upcoming.length).every((i) => identical(upcoming[i].$1, _window[i + 1]));
    if (!sameAsBefore) {
      await engine.truncateAfterCurrent();
      _window = [current, ...upcoming.map((u) => u.$1)];
      await engine.append([for (final u in upcoming) _item(u.$1, u.$2)]);
    }
    _publish();
    _schedulePersist();
  }

  EngineStatus? _lastEngineStatus;

  void _onEngineStatus(EngineStatus s) {
    final previous = _lastEngineStatus;
    _lastEngineStatus = s;
    final index = s.windowIndex;
    final indexChanged = previous?.windowIndex != index;
    if (!_loading && indexChanged && index != null && index > 0 && index < _window.length) {
      final entry = _window[index];
      unawaited(_serial(() => _advanceTo(entry)));
    }
    // React to the transition into "completed" only: pausing or seeking while
    // completed re-emits the same state and must not re-run end-of-queue.
    final becameCompleted = s.processing == EngineProcessing.completed &&
        previous?.processing != EngineProcessing.completed;
    if (!_loading && becameCompleted && s.windowIndex == _window.length - 1) {
      unawaited(_serial(_onQueueCompleted));
    }
    final playing = s.playing && s.processing != EngineProcessing.completed;
    final buffering = s.processing == EngineProcessing.loading || s.processing == EngineProcessing.buffering;
    if (playing != state.value.playing || buffering != state.value.buffering) {
      state.value = state.value.copyWith(playing: playing, buffering: buffering);
      if (!playing) unawaited(persist());
    }
  }

  /// Transport changes (Next, Previous, engine advances, end of queue) run
  /// one at a time, in order: overlapping ones desynchronised the queue from
  /// the engine, after which Next and Previous stopped following. A step
  /// that hangs (an engine that never answers) releases the line after 8 s.
  Future<void> _transport = Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() op) {
    final result = _transport.then((_) => op());
    _transport = result.then<void>((_) {}).timeout(const Duration(seconds: 8)).catchError((Object e) {
      _log.warning('Transport step failed or timed out', e);
    });
    return result;
  }

  /// Makes [entry] the current item if it is still ahead in the window
  /// (a no-op once something else already moved there or replaced it).
  Future<void> _advanceTo(QueueEntry entry) async {
    final index = _window.indexWhere((e) => identical(e, entry));
    if (index <= 0) return;
    await _advanceWithinWindow(index);
  }

  /// The engine moved on by itself (gapless transition) or via skip.
  Future<void> _advanceWithinWindow(int index) async {
    final entry = _window[index];
    await _finishCurrent(skipped: false, completedNaturally: true);
    // Move the queue cursor to the entry now playing.
    var moved = false;
    for (var i = 0; i < index && !moved; i++) {
      queue.advance(repeat == RepeatMode.one ? RepeatMode.all : repeat);
      moved = identical(queue.current, entry);
    }
    if (!moved) {
      await _loadCurrent(play: true);
      return;
    }
    _window = _window.sublist(index);
    await engine.removeFirst(index);
    // Dropping the finished items renumbers the window; engines may not
    // report that (the playing item is now index 0). Without this, the next
    // skip to index 1 looks like "no change" and the queue stops following.
    _lastEngineStatus = engine.currentStatus;
    _resetListenStats(Duration.zero);
    final track = await _trackFor(entry.trackId);
    if (track != null) {
      position.value = PositionState(duration: track.duration);
      _publish(track: track);
    }
    await _resyncUpcoming();
  }

  Future<void> _onQueueCompleted() async {
    await _finishCurrent(skipped: false, completedNaturally: true);
    if (repeat == RepeatMode.all && !queue.isEmpty) {
      queue.advance(RepeatMode.all);
      await _loadCurrent(play: true);
      return;
    }
    await engine.pause();
    await engine.seek(Duration.zero);
    _resetListenStats(Duration.zero);
    state.value = state.value.copyWith(playing: false);
  }

  void _onPosition(Duration p) {
    final delta = p - _lastPosition;
    if (state.value.playing && delta > Duration.zero && delta < const Duration(milliseconds: 1500)) {
      _listenedMs += delta.inMilliseconds;
      _maybeCount();
    }
    _lastPosition = p;
    position.value = PositionState(position: p, duration: position.value.duration, buffered: position.value.buffered);
  }

  void _onDuration(Duration? d) {
    if (d == null || d <= Duration.zero) return;
    position.value = PositionState(position: position.value.position, duration: d, buffered: position.value.buffered);
  }

  Future<void> _onFailure(EngineFailure f) async {
    final idx = f.windowIndex ?? 0;
    if (idx < 0 || idx >= _window.length) return;
    final entry = _window[idx];
    final track = _tracks[entry.trackId];
    _log.warning('Cannot play ${track?.uri ?? entry.trackId}: ${f.message} (code ${f.code})');
    final wasCurrent = idx == 0;
    await _dropUnplayable(entry.trackId, track, 'unsupported');
    if (wasCurrent) {
      await _loadCurrent(play: true);
    } else {
      await _resyncUpcoming();
    }
  }

  Future<void> _dropUnplayable(int trackId, Track? track, String reason) async {
    _showMessage(track == null ? 'Track unavailable' : 'Can’t play “${track.title}”');
    queue.removeTrack(trackId);
    _queueDirty = true;
    _tracks.remove(trackId);
    try {
      await library.markUnavailable(trackId, reason, hideDuplicates: true);
    } catch (e) {
      _log.warning('Could not mark $trackId unavailable', e);
    }
  }

  void _showMessage(String text) {
    state.value = state.value.copyWith(message: text);
    _messageTimer?.cancel();
    _messageTimer = Timer(const Duration(seconds: 4), () {
      state.value = state.value.copyWith(clearMessage: true);
    });
  }

  // ------------------------------------------------------------ statistics

  void _resetListenStats(Duration at) {
    _listenedMs = 0;
    _lastPosition = at;
    _countedCurrent = false;
  }

  /// Counts a play once half the track (or 4 minutes) has been heard.
  void _maybeCount() {
    if (_countedCurrent || _window.isEmpty) return;
    final t = _tracks[_window.first.trackId];
    final durationMs = position.value.duration.inMilliseconds > 0
        ? position.value.duration.inMilliseconds
        : (t?.durationMs ?? 0);
    final threshold = durationMs <= 0 ? 30000 : (durationMs ~/ 2).clamp(1, 240000);
    if (_listenedMs >= threshold && t != null) {
      _countedCurrent = true;
      unawaited(userData.recordPlay(t.id, listenedMs: _listenedMs, completed: false).then((_) {
        _updateTrack(t);
      }).catchError((Object e) => _log.warning('recordPlay failed', e)));
    }
  }

  Future<void> _finishCurrent({required bool skipped, bool completedNaturally = false}) async {
    if (_window.isEmpty) return;
    final t = _tracks[_window.first.trackId];
    if (t == null) return;
    if (!_countedCurrent && completedNaturally) {
      _countedCurrent = true;
      await userData.recordPlay(t.id, listenedMs: _listenedMs, completed: true);
    } else if (!_countedCurrent && skipped && _listenedMs > 0 && _listenedMs < 10000) {
      await userData.recordSkip(t.id);
    }
  }

  // -------------------------------------------------------------- publish

  void _publish({Track? track}) {
    final r = repeat == RepeatMode.one ? RepeatMode.off : repeat;
    state.value = state.value.copyWith(
      track: track,
      queueIndex: queue.position,
      queueLength: queue.length,
      hasNext: queue.hasNext(r),
      hasPrevious: queue.hasPrevious(r),
      queueVersion: state.value.queueVersion + (_queueDirty ? 1 : 0),
    );
  }

  // ---------------------------------------------------------- persistence

  void _schedulePersist() => unawaited(persist());

  Future<void> persist() async {
    try {
      await settings.savePlaybackSnapshot({
        'queue': queue.toJson(),
        'positionMs': engine.currentPosition.inMilliseconds,
        'shuffle': state.value.shuffle,
        'repeat': state.value.repeat.name,
        'volume': state.value.volume,
      });
      _queueDirty = false;
    } catch (e) {
      _log.warning('Could not persist playback state', e);
    }
  }

  Future<void> _restore() async {
    final snap = await settings.loadPlaybackSnapshot();
    final q = snap?['queue'];
    if (q is! Map) return;
    queue.restore(q.cast<String, Object?>());
    if (queue.isEmpty) return;
    final shuffle = snap!['shuffle'] == true;
    if (shuffle != queue.isShuffled) queue.setShuffle(shuffle);
    final positionMs = (snap['positionMs'] as num?)?.toInt() ?? 0;
    await _loadCurrent(play: false, position: Duration(milliseconds: positionMs));
  }
}
