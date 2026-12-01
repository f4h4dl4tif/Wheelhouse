import 'dart:async';
import 'dart:io';

import 'package:just_audio/just_audio.dart';

import '../core/logging.dart';
import 'audio_engine.dart';

/// [AudioEngine] backed by just_audio:
/// * Android — ExoPlayer (Media3), gapless playlist transitions, system EQ.
/// * iOS / macOS — AVQueuePlayer, gapless where AVFoundation supports it.
/// * Windows — just_audio_windows (WinRT MediaPlayer).
class JustAudioEngine implements AudioEngine {
  JustAudioEngine._(this._player, this._equalizer) {
    _subs.add(_player.playerStateStream.listen((_) => _emitStatus()));
    _subs.add(_player.currentIndexStream.listen((_) => _emitStatus()));
    _subs.add(_player.errorStream.listen((e) {
      _failures.add(EngineFailure(message: e.message ?? 'Playback error', code: e.code, windowIndex: e.index));
    }));
  }

  factory JustAudioEngine.create() {
    AndroidEqualizer? eq;
    if (Platform.isAndroid) eq = AndroidEqualizer();
    final player = AudioPlayer(
      audioPipeline: eq == null ? null : AudioPipeline(androidAudioEffects: [eq]),
      // We drive skipping ourselves so unplayable files can be reported.
      maxSkipsOnError: 0,
      // Interruptions, ducking and unplugging are handled engine-independently
      // by AudioFocus.
      handleInterruptions: false,
    );
    return JustAudioEngine._(player, eq == null ? null : _AndroidEq(eq));
  }

  final AudioPlayer _player;
  final EqualizerControl? _equalizer;
  final _log = AppLog.get('engine');
  final _status = StreamController<EngineStatus>.broadcast();
  final _failures = StreamController<EngineFailure>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];
  EngineStatus _last = const EngineStatus(playing: false, processing: EngineProcessing.idle, windowIndex: null);

  void _emitStatus() {
    final s = currentStatus;
    if (s == _last) return;
    _last = s;
    _status.add(s);
  }

  static EngineProcessing _map(ProcessingState s) => switch (s) {
        ProcessingState.idle => EngineProcessing.idle,
        ProcessingState.loading => EngineProcessing.loading,
        ProcessingState.buffering => EngineProcessing.buffering,
        ProcessingState.ready => EngineProcessing.ready,
        ProcessingState.completed => EngineProcessing.completed,
      };

  AudioSource _source(EngineItem item) => AudioSource.uri(item.uri, tag: item.key);

  @override
  String get name => 'System';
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
  EngineStatus get currentStatus => EngineStatus(
        playing: _player.playing,
        processing: _map(_player.processingState),
        windowIndex: _player.currentIndex,
      );

  @override
  Stream<EngineStatus> get status => _status.stream;
  @override
  Stream<Duration> get position => _player.createPositionStream(
        minPeriod: const Duration(milliseconds: 200),
        maxPeriod: const Duration(milliseconds: 500),
      );
  @override
  Stream<Duration?> get duration => _player.durationStream;
  @override
  Stream<Duration> get buffered => _player.bufferedPositionStream;
  @override
  Stream<EngineFailure> get failures => _failures.stream;
  @override
  Duration get currentPosition => _player.position;

  @override
  Future<void> load(List<EngineItem> window, {Duration position = Duration.zero}) async {
    try {
      await _player.setAudioSources(
        [for (final i in window) _source(i)],
        initialIndex: 0,
        initialPosition: position,
      );
    } on PlayerException catch (e) {
      _failures.add(EngineFailure(message: e.message ?? 'Cannot open file', code: e.code, windowIndex: e.index ?? 0));
    } on PlayerInterruptedException {
      // A newer load superseded this one; nothing to report.
    } catch (e) {
      _log.warning('load failed', e);
      _failures.add(EngineFailure(message: '$e', windowIndex: 0));
    }
  }

  @override
  Future<void> append(List<EngineItem> items) async {
    if (items.isEmpty) return;
    await _player.addAudioSources([for (final i in items) _source(i)]);
  }

  @override
  Future<void> removeFirst(int count) async {
    if (count <= 0) return;
    await _player.removeAudioSourceRange(0, count.clamp(0, _player.sequence.length));
  }

  @override
  Future<void> truncateAfterCurrent() async {
    final length = _player.sequence.length;
    final current = _player.currentIndex ?? 0;
    if (length > current + 1) await _player.removeAudioSourceRange(current + 1, length);
  }

  @override
  Future<void> skipToWindowIndex(int index) => _player.seek(Duration.zero, index: index);
  @override
  Future<void> play() async {
    // just_audio's play() completes when playback pauses; don't await it.
    unawaited(_player.play());
  }

  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume.clamp(0.0, 1.0));
  @override
  Future<void> setRepeatOne(bool enabled) => _player.setLoopMode(enabled ? LoopMode.one : LoopMode.off);
  @override
  EqualizerControl? get equalizer => _equalizer;

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _status.close();
    await _failures.close();
    await _player.dispose();
  }
}

class _AndroidEq implements EqualizerControl {
  _AndroidEq(this._eq);
  final AndroidEqualizer _eq;
  AndroidEqualizerParameters? _params;

  Future<AndroidEqualizerParameters> _p() async => _params ??= await _eq.parameters;

  @override
  Future<List<EqualizerBand>> bands() async {
    final p = await _p();
    return [for (final b in p.bands) EqualizerBand(centerHz: b.centerFrequency, gainDb: b.gain)];
  }

  @override
  ({double min, double max}) get gainRange {
    final p = _params;
    return p == null ? (min: -12.0, max: 12.0) : (min: p.minDecibels, max: p.maxDecibels);
  }

  @override
  Future<void> setEnabled(bool enabled) => _eq.setEnabled(enabled);

  @override
  Future<void> setGain(int bandIndex, double gainDb) async {
    final p = await _p();
    if (bandIndex < 0 || bandIndex >= p.bands.length) return;
    await p.bands[bandIndex].setGain(gainDb.clamp(p.minDecibels, p.maxDecibels));
  }
}
