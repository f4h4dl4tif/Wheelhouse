import 'dart:async';

import 'package:flutter/services.dart';

import '../core/logging.dart';
import 'audio_engine.dart';

/// URIs of library songs that only the system music player can play
/// (Apple Music subscription/DRM, or not downloaded): `applemusic://library/<persistentID>`.
const appleMusicScheme = 'applemusic';

Uri appleMusicUri(String persistentId) => Uri(scheme: appleMusicScheme, host: 'library', path: '/$persistentId');

String? appleMusicId(Uri uri) =>
    uri.scheme == appleMusicScheme && uri.pathSegments.isNotEmpty ? uri.pathSegments.last : null;

/// iOS: plays protected library songs through `MPMusicPlayerController
/// .applicationQueuePlayer` (see ios/Runner/SystemPlayer.swift). Apple's
/// player decrypts and renders the audio, so Wheelhouse's EQ, crossfade and
/// ReplayGain do not apply, and volume follows the system volume.
class SystemMusicEngine implements AudioEngine {
  SystemMusicEngine({MethodChannel? channel, EventChannel? events})
      : _channel = channel ?? const MethodChannel('app.wheelhouse/system_player'),
        _events = events ?? const EventChannel('app.wheelhouse/system_player/events') {
    _sub = _events.receiveBroadcastStream().listen(_onEvent, onError: (Object e) {
      _log.warning('System player events failed: $e');
    });
  }

  final MethodChannel _channel;
  final EventChannel _events;
  StreamSubscription<Object?>? _sub;
  final _log = AppLog.get('engine.system');

  final _status = StreamController<EngineStatus>.broadcast(sync: true);
  final _position = StreamController<Duration>.broadcast(sync: true);
  final _duration = StreamController<Duration?>.broadcast(sync: true);
  final _buffered = StreamController<Duration>.broadcast(sync: true);
  final _failures = StreamController<EngineFailure>.broadcast(sync: true);

  EngineStatus _current = const EngineStatus(playing: false, processing: EngineProcessing.idle, windowIndex: null);
  Duration _pos = Duration.zero;
  Duration? _dur;

  void _onEvent(Object? raw) {
    if (raw is! Map) return;
    final e = raw.cast<Object?, Object?>();
    if (e['error'] != null) {
      _failures.add(EngineFailure(
        message: e['error']! as String,
        windowIndex: (e['errorIndex'] as num?)?.toInt(),
      ));
    }
    final processing = switch (e['state']) {
      'loading' => EngineProcessing.loading,
      'completed' => EngineProcessing.completed,
      'idle' => EngineProcessing.idle,
      _ => EngineProcessing.ready,
    };
    final s = EngineStatus(
      playing: e['playing'] == true,
      processing: processing,
      windowIndex: (e['index'] as num?)?.toInt(),
    );
    if (s != _current) {
      _current = s;
      _status.add(s);
    }
    final p = e['positionMs'];
    if (p is num) {
      _pos = Duration(milliseconds: p.toInt());
      _position.add(_pos);
    }
    final d = e['durationMs'];
    if (d is num && d > 0) {
      final next = Duration(milliseconds: d.toInt());
      if (next != _dur) {
        _dur = next;
        _duration.add(next);
      }
    }
  }

  Future<void> _call(String method, [Object? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException catch (e) {
      _log.warning('$method failed: ${e.code} ${e.message}');
      _failures.add(EngineFailure(message: e.message ?? e.code, windowIndex: _current.windowIndex));
    } on MissingPluginException {
      _failures.add(const EngineFailure(message: 'System music player is not available on this device'));
    }
  }

  List<String> _ids(List<EngineItem> items) => [for (final i in items) appleMusicId(i.uri) ?? ''];

  @override
  String get name => 'System Music Player';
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
  EngineStatus get currentStatus => _current;

  @override
  Future<void> load(List<EngineItem> window, {Duration position = Duration.zero}) {
    _pos = position;
    _dur = null;
    _current = EngineStatus(playing: false, processing: EngineProcessing.loading, windowIndex: window.isEmpty ? null : 0);
    return _call('load', {'ids': _ids(window), 'positionMs': position.inMilliseconds});
  }

  @override
  Future<void> append(List<EngineItem> items) => _call('append', {'ids': _ids(items)});
  @override
  Future<void> removeFirst(int count) async {
    await _call('removeFirst', {'count': count});
    final i = _current.windowIndex;
    if (i != null) {
      _current = EngineStatus(playing: _current.playing, processing: _current.processing, windowIndex: i - count < 0 ? 0 : i - count);
    }
  }

  @override
  Future<void> truncateAfterCurrent() => _call('truncateAfterCurrent');
  @override
  Future<void> skipToWindowIndex(int index) => _call('skipTo', {'index': index});
  @override
  Future<void> play() => _call('play');
  @override
  Future<void> pause() => _call('pause');
  @override
  Future<void> stop() => _call('stop');
  @override
  Future<void> seek(Duration position) {
    _pos = position;
    return _call('seek', {'positionMs': position.inMilliseconds});
  }

  /// The system player follows the device volume; app volume is not settable.
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setRepeatOne(bool enabled) => _call('setRepeatOne', {'enabled': enabled});

  @override
  Future<void> dispose() async {
    await _call('stop');
    await _sub?.cancel();
    await _status.close();
    await _position.close();
    await _duration.close();
    await _buffered.close();
    await _failures.close();
  }
}
