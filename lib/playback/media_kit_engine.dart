import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../core/logging.dart';
import 'audio_engine.dart';
import 'mpv_audio_filters.dart';

/// [AudioEngine] on libmpv/FFmpeg via media_kit. One decoder stack on every
/// platform: all indexed formats play everywhere (including OGG/Opus on
/// Apple), plus a 10-band equaliser, ReplayGain and crossfade.
///
/// Two transition modes:
/// * **Gapless** (crossfade off): the window is mirrored into mpv's own
///   playlist with `gapless-audio` and playlist prefetch, so the next file is
///   decoded before the current one ends.
/// * **Crossfade**: two players alternate; near the end of a track the
///   next one starts on the idle player and the two are mixed with an
///   equal-power curve.
class MediaKitEngine implements AudioEngine {
  MediaKitEngine._(this._a, this._b) {
    _eq = _MpvEqualizer(this);
    _attach(_a);
    _attach(_b);
  }

  /// Creates the engine. [pcmProbePath] (development only) renders output to
  /// a WAV file instead of the sound card so transitions can be measured.
  static Future<MediaKitEngine> create({String? pcmProbePath}) async {
    MediaKit.ensureInitialized();
    Player make() => Player(
          configuration: const PlayerConfiguration(
            title: 'Wheelhouse',
            logLevel: bool.fromEnvironment('WH_MPV_VERBOSE') ? MPVLogLevel.v : MPVLogLevel.warn,
            bufferSize: 8 * 1024 * 1024,
          ),
        );
    final engine = MediaKitEngine._(make(), make());
    for (final p in [engine._a, engine._b]) {
      final native = p.platform as NativePlayer;
      await native.setProperty('vid', 'no');
      await native.setProperty('audio-display', 'no');
      await native.setProperty('gapless-audio', 'yes');
      await native.setProperty('prefetch-playlist', 'yes');
      await native.setProperty('replaygain', 'no');
      // Local files need no network-style demuxer cache.
      await native.setProperty('cache', 'no');
      if (pcmProbePath == 'null') {
        // Real-time paced but silent output: for exercising timing logic.
        await native.setProperty('ao', 'null');
      } else if (pcmProbePath != null) {
        await native.setProperty('ao', 'pcm');
        await native.setProperty(
            'ao-pcm-file', identical(p, engine._a) ? pcmProbePath : pcmProbePath.replaceFirst('.wav', '.b.wav'));
        await native.setProperty('ao-pcm-waveheader', 'yes');
        await native.setProperty('ao-pcm-append', 'yes');
      }
    }
    return engine;
  }

  final Player _a;
  final Player _b;
  late final _MpvEqualizer _eq;
  final _log = AppLog.get('engine.mpv');

  final _status = StreamController<EngineStatus>.broadcast();
  final _positions = StreamController<Duration>.broadcast();
  final _durations = StreamController<Duration?>.broadcast();
  final _buffered = StreamController<Duration>.broadcast();
  final _failures = StreamController<EngineFailure>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];

  /// The logical window (index 0 = oldest item the controller still holds).
  List<EngineItem> _items = [];
  int _index = 0;
  late Player _active = _a;
  Player get _idle => identical(_active, _a) ? _b : _a;

  bool _wantPlaying = false;
  bool _completed = false;
  bool _repeatOne = false;
  double _volume = 1.0;

  /// Linear factor from the EQ's anti-clipping pre-gain.
  double _preGain = 1.0;

  /// mpv volume for a linear amplitude factor of the user volume.
  double _mpv([double factor = 1]) => mpvVolumeFor(_volume * _preGain * factor);
  Duration _crossfade = Duration.zero;
  bool get _crossfadeMode => _crossfade > Duration.zero;

  // Crossfade state. Each player's gain is a function of its *own* playback
  // position, so the fade stays locked to the audio even if the system
  // stalls or output is not paced in real time.
  bool _fading = false;
  Player? _fadeOut;
  Player? _fadeIn;
  Duration _fadeOutStart = Duration.zero;
  Duration _fadeLength = Duration.zero;
  bool _fadeOutDone = false;
  bool _fadeInDone = false;
  Duration _duration = Duration.zero;
  Timer? _errorCheck;

  @override
  String get name => 'Universal (FFmpeg)';
  @override
  bool get bundledDecoders => true;
  @override
  bool get supportsCrossfade => true;
  @override
  bool get supportsReplayGain => true;
  @override
  EqualizerControl? get equalizer => _eq;

  NativePlayer _native(Player p) => p.platform as NativePlayer;

  Future<void> _setAll(String property, String value) async {
    for (final p in [_a, _b]) {
      await _native(p).setProperty(property, value);
    }
  }

  void _attach(Player p) {
    _subs.add(p.stream.position.listen((pos) {
      if (_fading) _onFadePosition(p, pos);
      if (!identical(p, _active)) return;
      _positions.add(pos);
      _maybeStartCrossfade(pos);
    }));
    _subs.add(p.stream.duration.listen((d) {
      if (!identical(p, _active)) return;
      _duration = d;
      _durations.add(d > Duration.zero ? d : null);
    }));
    _subs.add(p.stream.buffer.listen((b) {
      if (identical(p, _active)) _buffered.add(b);
    }));
    _subs.add(p.stream.playing.listen((_) => _emit()));
    _subs.add(p.stream.buffering.listen((_) => _emit()));
    _subs.add(p.stream.playlist.listen((pl) {
      if (!identical(p, _active) || _crossfadeMode) return;
      // Gapless mode: mpv's playlist mirrors the logical window 1:1.
      if (pl.index != _index && pl.index >= 0 && pl.index < _items.length) {
        _index = pl.index;
        _completed = false;
        _emit();
      }
    }));
    _subs.add(p.stream.completed.listen((done) {
      if (!done) return;
      if (_fading) {
        if (identical(p, _fadeOut)) _fadeOutDone = true;
        return;
      }
      if (!identical(p, _active)) return;
      unawaited(_onActiveCompleted());
    }));
    _subs.add(p.stream.log.listen((l) {
      // Known-benign messages from media_kit's defaults (no on-screen
      // controller in audio builds) are not worth surfacing.
      if (l.text.contains('_setProperty(osc') || l.text.contains('file cache') ||
          l.text.contains('cache data directory')) {
        return;
      }
      if (const bool.fromEnvironment('WH_MPV_VERBOSE') || l.level == 'error' || l.level == 'warn' || l.level == 'fatal') {
        _log.warning('mpv[${l.prefix}] ${l.text.trim()}');
      }
    }));
    _subs.add(p.stream.error.listen((message) {
      if (!identical(p, _active)) return;
      _log.warning('mpv: $message');
      // mpv reports errors without an item index. Only blame the current
      // item if, shortly after, it is still not playing at all.
      final suspect = _index;
      _errorCheck?.cancel();
      _errorCheck = Timer(const Duration(milliseconds: 1500), () {
        final st = _active.state;
        if (_wantPlaying && !st.playing && st.position == Duration.zero && _index == suspect) {
          _failures.add(EngineFailure(message: message, windowIndex: suspect));
        }
      });
    }));
  }

  Future<void> _onActiveCompleted() async {
    if (_crossfadeMode && _index < _items.length - 1 && !_repeatOne) {
      // Track ended before a fade could start (e.g. very short): advance.
      _index++;
      await _openOn(_active, _items[_index], play: true);
      _emit();
      return;
    }
    if (_index >= _items.length - 1) {
      _completed = true;
      _emit();
    }
  }

  EngineStatus _build() {
    final st = _active.state;
    final processing = _completed
        ? EngineProcessing.completed
        : (_items.isEmpty
            ? EngineProcessing.idle
            : (st.buffering ? EngineProcessing.buffering : EngineProcessing.ready));
    return EngineStatus(
      playing: st.playing || (_fading && _wantPlaying),
      processing: processing,
      windowIndex: _items.isEmpty ? null : _index,
    );
  }

  EngineStatus? _last;
  void _emit() {
    final s = _build();
    if (s == _last) return;
    _last = s;
    _status.add(s);
  }

  Media _media(EngineItem item, {Duration? start}) {
    final uri = item.uri;
    final resource = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
    return Media(resource, start: start != null && start > Duration.zero ? start : null);
  }

  Future<void> _openOn(Player p, EngineItem item, {required bool play, Duration? start}) async {
    await p.setVolume(_mpv());
    await p.open(_media(item, start: start), play: play);
  }

  // ----------------------------------------------------------- AudioEngine

  @override
  Stream<EngineStatus> get status => _status.stream;
  @override
  Stream<Duration> get position => _positions.stream;
  @override
  Stream<Duration?> get duration => _durations.stream;
  @override
  Stream<Duration> get buffered => _buffered.stream;
  @override
  Stream<EngineFailure> get failures => _failures.stream;
  @override
  Duration get currentPosition => _active.state.position;
  @override
  EngineStatus get currentStatus => _build();

  @override
  Future<void> load(List<EngineItem> window, {Duration position = Duration.zero}) async {
    _cancelFade();
    _items = List.of(window);
    _index = 0;
    _completed = false;
    _wantPlaying = false;
    await _idle.stop();
    if (_items.isEmpty) {
      await _active.stop();
      _emit();
      return;
    }
    await _active.setVolume(_mpv());
    if (_crossfadeMode) {
      await _openOn(_active, _items.first, play: false, start: position);
    } else {
      await _active.open(
        Playlist([
          _media(_items.first, start: position),
          for (final i in _items.skip(1)) _media(i),
        ]),
        play: false,
      );
    }
    await _active.setPlaylistMode(_repeatOne ? PlaylistMode.single : PlaylistMode.none);
    _emit();
  }

  @override
  Future<void> append(List<EngineItem> items) async {
    if (items.isEmpty) return;
    _items.addAll(items);
    _completed = false;
    if (!_crossfadeMode) {
      for (final i in items) {
        await _active.add(_media(i));
      }
    }
  }

  @override
  Future<void> removeFirst(int count) async {
    final n = count.clamp(0, _index);
    if (n == 0) return;
    _items.removeRange(0, n);
    _index -= n;
    if (!_crossfadeMode) {
      for (var i = 0; i < n; i++) {
        await _active.remove(0);
      }
    }
    _emit();
  }

  @override
  Future<void> truncateAfterCurrent() async {
    if (_fading) _cancelFade(keepIncoming: false);
    final keep = _index + 1;
    if (_items.length <= keep) return;
    final removed = _items.length - keep;
    _items.removeRange(keep, _items.length);
    if (!_crossfadeMode) {
      for (var i = 0; i < removed; i++) {
        await _active.remove(keep);
      }
    }
  }

  @override
  Future<void> skipToWindowIndex(int index) async {
    if (index < 0 || index >= _items.length) return;
    _cancelFade();
    _completed = false;
    _index = index;
    if (_crossfadeMode) {
      await _openOn(_active, _items[index], play: _wantPlaying);
    } else {
      await _active.jump(index);
      if (_wantPlaying) await _active.play();
    }
    _emit();
  }

  @override
  Future<void> play() async {
    _wantPlaying = true;
    if (_completed) {
      _completed = false;
      await _active.seek(Duration.zero);
    }
    await _active.play();
    if (_fading) await _idle.play();
    _emit();
  }

  @override
  Future<void> pause() async {
    _wantPlaying = false;
    await _active.pause();
    if (_fading) await _idle.pause();
    _emit();
  }

  @override
  Future<void> stop() async {
    _wantPlaying = false;
    _cancelFade();
    _items = [];
    _index = 0;
    await _a.stop();
    await _b.stop();
    _emit();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_fading) _cancelFade(keepIncoming: false);
    await _active.seek(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    if (!_fading) await _active.setVolume(_mpv());
  }

  @override
  Future<void> setRepeatOne(bool enabled) async {
    _repeatOne = enabled;
    if (enabled) _cancelFade(keepIncoming: false);
    await _active.setPlaylistMode(enabled ? PlaylistMode.single : PlaylistMode.none);
  }

  @override
  Future<void> setCrossfade(Duration duration) async {
    final wasMode = _crossfadeMode;
    _crossfade = duration;
    if (wasMode == _crossfadeMode || _items.isEmpty) return;
    // Switching transition mode: rebuild the window around the current
    // position (a brief reload, only when the setting changes).
    final items = _items.sublist(_index);
    final pos = _active.state.position;
    final playing = _wantPlaying;
    await load(items, position: pos);
    if (playing) await play();
    // The controller's window index restarts at the current item.
    _emit();
  }

  @override
  Future<void> setReplayGain(ReplayGainMode mode) => _setAll('replaygain', switch (mode) {
        ReplayGainMode.off => 'no',
        ReplayGainMode.track => 'track',
        ReplayGainMode.album => 'album',
      });

  // ------------------------------------------------------------ crossfade

  void _maybeStartCrossfade(Duration pos) {
    if (!_crossfadeMode || _fading || _repeatOne || !_wantPlaying) return;
    if (_index >= _items.length - 1) return;
    final start = crossfadeStart(_duration, _crossfade);
    if (start == null || pos < start) return;
    unawaited(_startFade(_duration - start));
  }

  Future<void> _startFade(Duration length) async {
    _fading = true;
    _fadeOut = _active;
    _fadeIn = _idle;
    _fadeOutStart = _active.state.position;
    _fadeLength = length;
    _fadeOutDone = false;
    _fadeInDone = false;
    _log.fine('crossfade start at ${_fadeOutStart.inMilliseconds} ms, length ${length.inMilliseconds} ms, '
        'into item ${_index + 1}, wall=${DateTime.now().millisecondsSinceEpoch % 100000}');
    final next = _items[_index + 1];
    await _fadeIn!.setVolume(0);
    await _fadeIn!.open(_media(next), play: true);
  }

  void _onFadePosition(Player p, Duration pos) {
    final len = _fadeLength.inMilliseconds;
    if (len <= 0) return;
    if (identical(p, _fadeOut) && !_fadeOutDone) {
      final t = (pos - _fadeOutStart).inMilliseconds / len;
      _logFade('out', t, crossfadeGains(t).outgoing);
      unawaited(p.setVolume(_mpv(crossfadeGains(t).outgoing)));
      if (t >= 1) _fadeOutDone = true;
    } else if (identical(p, _fadeIn) && !_fadeInDone) {
      final t = pos.inMilliseconds / len;
      _logFade('in', t, crossfadeGains(t).incoming);
      unawaited(p.setVolume(_mpv(crossfadeGains(t).incoming)));
      if (t >= 1) _fadeInDone = true;
    }
    // Hand over once the incoming track is at full level; the outgoing one
    // is silent by then (or finished: see [_onActiveCompleted]).
    if (_fadeInDone) unawaited(_finishFade());
  }

  int _lastFadeLogStep = -1;
  void _logFade(String side, double t, double gain) {
    final step = (t.clamp(0.0, 1.0) * 4).floor() + (side == 'in' ? 100 : 0);
    if (step == _lastFadeLogStep) return;
    _lastFadeLogStep = step;
    _log.fine('crossfade $side t=${t.toStringAsFixed(2)} gain=${gain.toStringAsFixed(2)} '
        'wall=${DateTime.now().millisecondsSinceEpoch % 100000}');
  }

  Future<void> _finishFade() async {
    if (!_fading) return;
    final outgoing = _fadeOut!;
    final incoming = _fadeIn!;
    _fading = false;
    _fadeOut = null;
    _fadeIn = null;
    _active = incoming;
    _index++;
    _completed = false;
    await outgoing.stop();
    await incoming.setVolume(_mpv());
    _log.fine('crossfade done, now on item $_index, wall=${DateTime.now().millisecondsSinceEpoch % 100000}');
    _emit();
  }

  void _cancelFade({bool keepIncoming = false}) {
    if (!_fading) return;
    _fading = false;
    final incoming = _fadeIn;
    _fadeOut = null;
    _fadeIn = null;
    if (incoming != null) unawaited(incoming.stop());
    unawaited(_active.setVolume(_mpv()));
  }

  // ---------------------------------------------------------------- misc

  Future<void> applyAudioFilter(String af, double preGainDb) async {
    _preGain = dbToAmplitude(preGainDb);
    await _setAll('af', af);
    _log.fine('Audio filter: ${af.isEmpty ? '(none)' : af}, pre-gain ${preGainDb.toStringAsFixed(1)} dB');
    if (!_fading) await _active.setVolume(_mpv());
  }

  @override
  Future<void> dispose() async {
    _cancelFade();
    _errorCheck?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _a.dispose();
    await _b.dispose();
    await _status.close();
    await _positions.close();
    await _durations.close();
    await _buffered.close();
    await _failures.close();
  }
}

/// 10-band graphic EQ implemented as an FFmpeg filter chain.
class _MpvEqualizer implements EqualizerControl {
  _MpvEqualizer(this._engine);
  final MediaKitEngine _engine;
  final List<double> _gains = List.filled(universalEqBands.length, 0);
  bool _enabled = false;
  bool _scheduled = false;

  @override
  ({double min, double max}) get gainRange => (min: -12.0, max: 12.0);

  @override
  Future<List<EqualizerBand>> bands() async => [
        for (var i = 0; i < universalEqBands.length; i++)
          EqualizerBand(centerHz: universalEqBands[i], gainDb: _gains[i]),
      ];

  @override
  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    _schedule();
  }

  @override
  Future<void> setGain(int bandIndex, double gainDb) async {
    if (bandIndex < 0 || bandIndex >= _gains.length) return;
    _gains[bandIndex] = gainDb.clamp(-12.0, 12.0);
    _schedule();
  }

  /// Coalesces a burst of per-band updates into one filter change. A timer
  /// (not a microtask) so updates awaited one after another still batch.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    Timer(Duration.zero, () {
      _scheduled = false;
      final f = _enabled ? equalizerFilter(_gains) : (af: '', preGainDb: 0.0);
      unawaited(_engine.applyAudioFilter(f.af, f.preGainDb));
    });
  }
}
