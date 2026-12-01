import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' as svc;
import 'package:smtc_windows/smtc_windows.dart' hide RepeatMode;

import '../core/logging.dart';
import '../data/models/app_settings.dart';
import '../library/artwork/artwork_repository.dart';
import 'playback_controller.dart';
import 'playback_state.dart';

/// Publishes playback to the operating system and routes remote commands
/// (lock screen, notification, headset/Bluetooth buttons, media keys,
/// Control Center, Windows media overlay) back to the controller.
abstract interface class MediaSessionBridge {
  Future<void> start();
  Future<void> dispose();
}

Future<MediaSessionBridge?> createMediaSession(
  PlaybackController controller,
  ArtworkRepository artwork,
) async {
  final log = AppLog.get('media-session');
  try {
    if (Platform.isWindows) {
      final b = WindowsSmtcBridge(controller, artwork);
      await b.start();
      return b;
    }
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      final b = AudioServiceBridge(controller, artwork);
      await b.start();
      return b;
    }
  } catch (e, s) {
    // Playback keeps working in-app even if the OS integration fails.
    log.severe('Media session unavailable', e, s);
  }
  return null;
}

// ---------------------------------------------------------------------------
// Android / iOS / macOS via audio_service
// ---------------------------------------------------------------------------

class AudioServiceBridge implements MediaSessionBridge {
  AudioServiceBridge(this.controller, this.artwork);
  final PlaybackController controller;
  final ArtworkRepository artwork;
  _Handler? _handler;

  @override
  Future<void> start() async {
    _handler = await svc.AudioService.init(
      builder: () => _Handler(controller, artwork),
      config: const svc.AudioServiceConfig(
        androidNotificationChannelId: 'app.wheelhouse.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationChannelDescription: 'Media controls for Wheelhouse',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
        androidNotificationIcon: 'drawable/ic_stat_wheel',
        fastForwardInterval: Duration(seconds: 10),
        rewindInterval: Duration(seconds: 10),
      ),
    );
    _handler!.attach();
  }

  @override
  Future<void> dispose() async => _handler?.detach();
}

class _Handler extends svc.BaseAudioHandler with svc.SeekHandler {
  _Handler(this.c, this.artwork);
  final PlaybackController c;
  final ArtworkRepository artwork;
  int? _lastTrackId;
  String? _lastArtKey;

  void attach() {
    c.state.addListener(_sync);
    c.position.addListener(_syncPositionCoarse);
    _sync();
  }

  void detach() {
    c.state.removeListener(_sync);
    c.position.removeListener(_syncPositionCoarse);
  }

  Duration _lastPushed = Duration.zero;

  /// The OS extrapolates position from the last update; only push on jumps.
  void _syncPositionCoarse() {
    final p = c.position.value.position;
    if ((p - _lastPushed).abs() > const Duration(seconds: 2)) _pushState(c.state.value);
  }

  void _sync() {
    final s = c.state.value;
    final t = s.track;
    if (t == null) {
      if (_lastTrackId != null) mediaItem.add(null);
      _lastTrackId = null;
    } else if (t.id != _lastTrackId || t.artworkHash != _lastArtKey) {
      _lastTrackId = t.id;
      _lastArtKey = t.artworkHash;
      final item = svc.MediaItem(
        id: '${t.id}',
        title: t.title,
        artist: t.artist,
        album: t.album,
        genre: t.genre,
        duration: t.durationMs > 0 ? t.duration : null,
        rating: t.rating > 0 ? svc.Rating.newStarRating(svc.RatingStyle.range5stars, t.rating) : null,
      );
      mediaItem.add(item);
      final key = t.artworkHash;
      if (key != null) {
        unawaited(artwork.resolvePath(key).then((path) {
          if (path != null && _lastTrackId == t.id) {
            mediaItem.add(item.copyWith(artUri: Uri.file(path)));
          }
        }));
      }
    }
    _pushState(s);
  }

  void _pushState(PlaybackState s) {
    _lastPushed = c.position.value.position;
    playbackState.add(svc.PlaybackState(
      controls: [
        svc.MediaControl.skipToPrevious,
        s.playing ? svc.MediaControl.pause : svc.MediaControl.play,
        svc.MediaControl.skipToNext,
      ],
      systemActions: const {
        svc.MediaAction.seek,
        svc.MediaAction.seekForward,
        svc.MediaAction.seekBackward,
        svc.MediaAction.setRepeatMode,
        svc.MediaAction.setShuffleMode,
        svc.MediaAction.setRating,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: !s.hasTrack
          ? svc.AudioProcessingState.idle
          : (s.buffering ? svc.AudioProcessingState.buffering : svc.AudioProcessingState.ready),
      playing: s.playing,
      updatePosition: c.position.value.position,
      bufferedPosition: c.position.value.buffered,
      speed: 1.0,
      queueIndex: s.queueIndex,
      repeatMode: switch (s.repeat) {
        RepeatMode.off => svc.AudioServiceRepeatMode.none,
        RepeatMode.all => svc.AudioServiceRepeatMode.all,
        RepeatMode.one => svc.AudioServiceRepeatMode.one,
      },
      shuffleMode: s.shuffle ? svc.AudioServiceShuffleMode.all : svc.AudioServiceShuffleMode.none,
    ));
  }

  @override
  Future<void> play() => c.play();
  @override
  Future<void> pause() => c.pause();
  @override
  Future<void> stop() async {
    await c.pause();
    await super.stop();
  }

  @override
  Future<void> skipToNext() => c.next();
  @override
  Future<void> skipToPrevious() => c.previous();
  @override
  Future<void> seek(Duration position) => c.seek(position);
  @override
  Future<void> fastForward() => c.seekRelative(const Duration(seconds: 10));
  @override
  Future<void> rewind() => c.seekRelative(const Duration(seconds: -10));
  @override
  Future<void> setRepeatMode(svc.AudioServiceRepeatMode repeatMode) => c.setRepeat(switch (repeatMode) {
        svc.AudioServiceRepeatMode.none => RepeatMode.off,
        svc.AudioServiceRepeatMode.one => RepeatMode.one,
        _ => RepeatMode.all,
      });
  @override
  Future<void> setShuffleMode(svc.AudioServiceShuffleMode shuffleMode) =>
      c.setShuffle(shuffleMode != svc.AudioServiceShuffleMode.none);
  @override
  Future<void> setRating(svc.Rating rating, [Map<String, dynamic>? extras]) =>
      c.setRating(rating.getRatingStyle() == svc.RatingStyle.heart
          ? (rating.hasHeart() ? 5 : 0)
          : (rating.isRated() ? rating.getStarRating().round() : 0));

  /// Headset hook: single = play/pause, double = next, triple = previous.
  @override
  Future<void> click([svc.MediaButton button = svc.MediaButton.media]) async {
    switch (button) {
      case svc.MediaButton.media:
        await c.togglePlayPause();
      case svc.MediaButton.next:
        await c.next();
      case svc.MediaButton.previous:
        await c.previous();
    }
  }

  @override
  Future<void> onTaskRemoved() async {
    // Keep playing in the background when swiped away while playing (Android
    // convention); otherwise stop the service.
    if (!c.state.value.playing) await stop();
  }
}

// ---------------------------------------------------------------------------
// Windows System Media Transport Controls
// ---------------------------------------------------------------------------

/// Not verified on hardware in this repository's CI (no Windows host);
/// see docs/PLATFORMS.md.
class WindowsSmtcBridge implements MediaSessionBridge {
  WindowsSmtcBridge(this.c, this.artwork);
  final PlaybackController c;
  final ArtworkRepository artwork;
  SMTCWindows? _smtc;
  StreamSubscription<PressedButton>? _buttons;
  int? _lastTrackId;

  @override
  Future<void> start() async {
    await SMTCWindows.initialize();
    final smtc = _smtc = SMTCWindows(
      config: const SMTCConfig(
        playEnabled: true,
        pauseEnabled: true,
        nextEnabled: true,
        prevEnabled: true,
        stopEnabled: false,
        fastForwardEnabled: false,
        rewindEnabled: false,
      ),
    );
    _buttons = smtc.buttonPressStream.listen((b) {
      switch (b) {
        case PressedButton.play:
          unawaited(c.play());
        case PressedButton.pause:
          unawaited(c.pause());
        case PressedButton.next:
          unawaited(c.next());
        case PressedButton.previous:
          unawaited(c.previous());
        default:
          break;
      }
    });
    c.state.addListener(_sync);
    _sync();
  }

  void _sync() {
    final smtc = _smtc;
    if (smtc == null) return;
    final s = c.state.value;
    final t = s.track;
    if (t != null && t.id != _lastTrackId) {
      _lastTrackId = t.id;
      unawaited(() async {
        final art = t.artworkHash == null ? null : await artwork.resolvePath(t.artworkHash!);
        await smtc.updateMetadata(MusicMetadata(
          title: t.title,
          artist: t.artist,
          album: t.album,
          albumArtist: t.albumArtist,
          thumbnail: art == null ? null : Uri.file(art).toString(),
        ));
      }());
    }
    unawaited(smtc.setPlaybackStatus(
      t == null ? PlaybackStatus.stopped : (s.playing ? PlaybackStatus.playing : PlaybackStatus.paused),
    ));
  }

  @override
  Future<void> dispose() async {
    c.state.removeListener(_sync);
    await _buttons?.cancel();
    await _smtc?.dispose();
  }
}
