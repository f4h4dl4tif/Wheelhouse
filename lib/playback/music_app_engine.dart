import 'dart:async';

import 'package:flutter/services.dart';

import '../core/logging.dart';
import 'audio_engine.dart';

/// URIs of Music-app library songs on macOS: `musicapp://library/<persistentID hex>`.
const musicAppScheme = 'musicapp';

Uri musicAppUri(String persistentIdHex) => Uri(scheme: musicAppScheme, host: 'library', path: '/$persistentIdHex');

String? musicAppId(Uri uri) =>
    uri.scheme == musicAppScheme && uri.pathSegments.isNotEmpty ? uri.pathSegments.last.toLowerCase() : null;

/// One poll of the Music app's player.
class MusicAppPoll {
  const MusicAppPoll({required this.state, this.id, this.position = Duration.zero, this.duration, this.error});

  factory MusicAppPoll.fromMap(Map<Object?, Object?> m) => MusicAppPoll(
        state: m['state'] as String? ?? 'stopped',
        id: m['id'] as String?,
        position: Duration(milliseconds: (m['positionMs'] as num?)?.toInt() ?? 0),
        duration: (m['durationMs'] as num?) == null || (m['durationMs'] as num) <= 0
            ? null
            : Duration(milliseconds: (m['durationMs'] as num).toInt()),
        error: m['error'] as String?,
      );

  /// playing | paused | stopped (others are treated as paused).
  final String state;
  final String? id;
  final Duration position;
  final Duration? duration;
  final String? error;
}

/// Native seam (macos/Runner/MusicAppPlayer.swift); replaced in tests.
abstract interface class MusicAppTransport {
  Future<void> play(String id, Duration position);
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration position);
  Stream<MusicAppPoll> get polls;
}

class MethodChannelMusicAppTransport implements MusicAppTransport {
  static const _channel = MethodChannel('app.wheelhouse/music_app_player');
  static const _events = EventChannel('app.wheelhouse/music_app_player/events');

  @override
  Future<void> play(String id, Duration position) =>
      _channel.invokeMethod<void>('play', {'id': id, 'positionMs': position.inMilliseconds});
  @override
  Future<void> pause() => _channel.invokeMethod<void>('pause');
  @override
  Future<void> resume() => _channel.invokeMethod<void>('resume');
  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');
  @override
  Future<void> seek(Duration position) =>
      _channel.invokeMethod<void>('seek', {'positionMs': position.inMilliseconds});
  @override
  late final Stream<MusicAppPoll> polls = _events
      .receiveBroadcastStream()
      .map((e) => MusicAppPoll.fromMap((e as Map).cast<Object?, Object?>()));
}

/// macOS: plays Music-library songs (including Apple Music subscription
/// songs) by remote-controlling the Music app, one song at a time. The
/// window/queue is kept here; Music is told to play each song "once", and
/// the end of a song is detected from the polled player state.
///
/// Music renders the audio, so Wheelhouse's EQ, crossfade and ReplayGain do
/// not apply and volume is Music's own.
class MusicAppEngine implements AudioEngine {
  MusicAppEngine({
    MusicAppTransport? transport,
    this.startTimeout = const Duration(seconds: 15),
    this.haltHold = const Duration(seconds: 30),
  })
      : _transport = transport ?? MethodChannelMusicAppTransport() {
    _sub = _transport.polls.listen(_onPoll, onError: (Object e) => _log.warning('Music app polling failed: $e'));
  }

  final MusicAppTransport _transport;

  /// How long Music may take to report a requested song before it fails.
  final Duration startTimeout;
  late final StreamSubscription<MusicAppPoll> _sub;
  final _log = AppLog.get('engine.musicapp');

  final _status = StreamController<EngineStatus>.broadcast(sync: true);
  final _position = StreamController<Duration>.broadcast(sync: true);
  final _duration = StreamController<Duration?>.broadcast(sync: true);
  final _buffered = StreamController<Duration>.broadcast(sync: true);
  final _failures = StreamController<EngineFailure>.broadcast(sync: true);

  List<EngineItem> _window = [];
  int _index = 0;
  bool _playing = false;
  bool _completed = false;
  bool _repeatOne = false;

  /// Song loaded but not yet sent to Music (Music starts playing on "play").
  Duration? _pendingStart;

  /// A play command is in flight: ignore polls until Music reports the song.
  DateTime? _startedAt;

  /// When Wheelhouse last paused or stopped Music. Music ignores a pause
  /// that arrives while a song is still loading and starts playing once it
  /// has loaded, which for a streamed Apple Music song can take well over
  /// the native side's few seconds of repeating it. Until Music confirms it
  /// has stopped (or [haltHold] passes), a "playing" report for the song
  /// Wheelhouse started is paused again, and does not flip Wheelhouse back
  /// to playing. After the confirmation, playing again is the user's own
  /// choice in Music and is left alone.
  DateTime? _haltedAt;
  final Duration haltHold;
  static const _repauseEvery = Duration(seconds: 1);

  /// A pause or stop is being held: Music has not yet confirmed it.
  bool _holding = false;

  /// Whether a non-playing report may end the hold. Not while Music is still
  /// loading the song: it reports "paused" then, and starts playing later.
  bool _holdConfirmable = false;

  /// Persistent ID of the song Wheelhouse last asked Music to play.
  String? _lastStartedId;
  DateTime? _lastRepause;

  bool get _recentlyHalted =>
      _holding && _haltedAt != null && DateTime.now().difference(_haltedAt!) < haltHold;

  void _hold({required bool confirmable}) {
    _haltedAt = DateTime.now();
    _holding = true;
    _holdConfirmable = confirmable;
    _lastRepause = null;
  }

  void _release() {
    _haltedAt = null;
    _holding = false;
  }

  /// Keeps a held pause or stop in force.
  void _enforceHold(MusicAppPoll p) {
    if (!_recentlyHalted) {
      _holding = false;
      return;
    }
    final id = _lastStartedId;
    final ourSong = id == null || p.id == id;
    if (p.state == 'playing') {
      if (!ourSong) {
        // The user picked another song in Music: theirs, not ours to stop.
        _release();
        return;
      }
      // Music is past loading now: its next non-playing report is real.
      _holdConfirmable = true;
      final now = DateTime.now();
      if (_lastRepause == null || now.difference(_lastRepause!) >= _repauseEvery) {
        _lastRepause = now;
        unawaited(_transport.pause().catchError((Object _) {}));
      }
      return;
    }
    // Music reports paused or stopped. While it was still loading the song
    // that proves nothing (it starts once loaded); once a song that was
    // playing stops, Music has really obeyed.
    if (_holdConfirmable) _holding = false;
  }
  Duration _pos = Duration.zero;
  Duration? _dur;
  EngineStatus _last = const EngineStatus(playing: false, processing: EngineProcessing.idle, windowIndex: null);

  String? get _currentId => _window.isEmpty ? null : musicAppId(_window[_index].uri);

  void _emit() {
    final s = EngineStatus(
      playing: _playing && !_completed,
      processing: _window.isEmpty
          ? EngineProcessing.idle
          : _completed
              ? EngineProcessing.completed
              : _startedAt != null
                  ? EngineProcessing.loading
                  : EngineProcessing.ready,
      windowIndex: _window.isEmpty ? null : _index,
    );
    if (s == _last) return;
    _last = s;
    _status.add(s);
  }

  Future<void> _start(Duration position) async {
    final id = _currentId;
    if (id == null) return;
    _pendingStart = null;
    _completed = false;
    _release();
    _lastStartedId = id;
    _startedAt = DateTime.now();
    _pos = position;
    _dur = null;
    _emit();
    try {
      await _transport.play(id, position);
    } on PlatformException catch (e) {
      _startedAt = null;
      _playing = false;
      _emit();
      _failures.add(EngineFailure(
        message: switch (e.code) {
          'denied' => 'Allow Wheelhouse to control Music in System Settings > Privacy & Security > Automation',
          'notFound' => 'This song is no longer in the Music library',
          'notInstalled' => 'The Music app is not installed',
          _ => e.message ?? 'Music could not play this song',
        },
        windowIndex: _index,
      ));
    }
  }

  void _onPoll(MusicAppPoll p) {
    if (p.error == 'denied') {
      _failures.add(const EngineFailure(
          message: 'Allow Wheelhouse to control Music in System Settings > Privacy & Security > Automation'));
      return;
    }
    _enforceHold(p);
    final id = _currentId;
    if (id == null) return;
    final ours = p.id == id;
    final started = _startedAt;
    if (started != null) {
      if (ours && p.state == 'playing') {
        _startedAt = null;
      } else {
        if (DateTime.now().difference(started) > startTimeout) {
          _startedAt = null;
          _playing = false;
          _emit();
          _failures.add(EngineFailure(message: 'Music did not start this song', windowIndex: _index));
        }
        return;
      }
    }
    if (ours) {
      _pos = p.position;
      _position.add(_pos);
      if (p.duration != null && p.duration != _dur) {
        _dur = p.duration;
        _duration.add(_dur);
      }
      _playing = p.state == 'playing' && !(_recentlyHalted && !_playing);
      _emit();
      return;
    }
    // Music stopped (the song played "once" to its end) or moved on.
    if (_playing && (p.state == 'stopped' || p.id != id) && _nearEnd) {
      unawaited(_advance());
      return;
    }
    if (_playing && p.state != 'playing') {
      _playing = false; // stopped or taken over in Music itself
      _emit();
    }
  }

  bool get _nearEnd {
    final d = _dur;
    return d == null || _pos >= d - const Duration(seconds: 3);
  }

  Future<void> _advance() async {
    if (_repeatOne) {
      await _start(Duration.zero);
      return;
    }
    if (_index < _window.length - 1) {
      _index++;
      await _start(Duration.zero);
      return;
    }
    _completed = true;
    _playing = false;
    _emit();
  }

  // ------------------------------------------------------------ engine API

  @override
  String get name => 'Music App';
  @override
  bool get bundledDecoders => false;
  @override
  bool get supportsCrossfade => false;
  @override
  bool get supportsReplayGain => false;
  @override
  Future<void> setCrossfade(Duration duration) async {}
  @override
  Future<void> setReplayGain(ReplayGainMode mode) async {}
  @override
  EqualizerControl? get equalizer => null;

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
  Duration get currentPosition => _pos;
  @override
  EngineStatus get currentStatus => _last;

  @override
  Future<void> load(List<EngineItem> window, {Duration position = Duration.zero}) async {
    final wasActive = _playing || _startedAt != null;
    _window = List.of(window);
    _index = 0;
    _completed = false;
    _startedAt = null;
    _pos = position;
    _dur = null;
    _pendingStart = position;
    if (wasActive) {
      _playing = false;
      await _transport.pause();
    }
    _emit();
  }

  @override
  Future<void> append(List<EngineItem> items) async => _window.addAll(items);

  @override
  Future<void> removeFirst(int count) async {
    count = count.clamp(0, _index);
    _window.removeRange(0, count);
    _index -= count;
    _last = EngineStatus(playing: _last.playing, processing: _last.processing, windowIndex: _index);
  }

  @override
  Future<void> truncateAfterCurrent() async {
    if (_index + 1 < _window.length) _window.removeRange(_index + 1, _window.length);
  }

  @override
  Future<void> skipToWindowIndex(int index) async {
    if (index < 0 || index >= _window.length) return;
    _index = index;
    _completed = false;
    if (_playing || _startedAt != null) {
      await _start(Duration.zero);
    } else {
      _pendingStart = Duration.zero;
      _pos = Duration.zero;
      _emit();
    }
  }

  @override
  Future<void> play() async {
    if (_window.isEmpty) return;
    _playing = true;
    final pending = _pendingStart;
    if (pending != null || _completed) {
      await _start(pending ?? Duration.zero);
    } else {
      _release();
      _emit();
      await _transport.resume();
    }
  }

  @override
  Future<void> pause() async {
    _playing = false;
    // Music had confirmed the song was playing: a later "paused" report
    // means it obeyed. Still loading: it may start later, keep holding.
    _hold(confirmable: _startedAt == null && _lastStartedId != null);
    // Paused while Music was still loading the song: not a failure to start.
    _startedAt = null;
    _emit();
    // Always tell Music: it may be playing even though this engine has not
    // started the current song (left over from before, or still loading).
    await _transport.pause();
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _hold(confirmable: _startedAt == null && _lastStartedId != null);
    _startedAt = null;
    _window = [];
    _index = 0;
    _emit();
    // Always tell Music (a no-op when it is not running): handing over to
    // Wheelhouse's own engine must silence it even if this engine never
    // started the song Music is playing.
    await _transport.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    _pos = position;
    if (_pendingStart != null) {
      _pendingStart = position;
    } else {
      await _transport.seek(position);
    }
  }

  /// Music keeps its own volume; Wheelhouse does not override it.
  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setRepeatOne(bool enabled) async => _repeatOne = enabled;

  @override
  Future<void> dispose() async {
    await _sub.cancel();
    await _status.close();
    await _position.close();
    await _duration.close();
    await _buffered.close();
    await _failures.close();
  }
}
