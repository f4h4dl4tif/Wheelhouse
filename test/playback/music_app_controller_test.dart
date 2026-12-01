import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/data/models/app_settings.dart';
import 'package:wheelhouse/data/queries.dart';
import 'package:wheelhouse/data/repositories/settings_repository.dart';
import 'package:wheelhouse/playback/music_app_engine.dart';
import 'package:wheelhouse/playback/playback_controller.dart';
import 'package:wheelhouse/playback/routing_engine.dart';

import '../data/repositories_test.dart' show seed;
import '../support/fake_engine.dart';
import '../support/test_library.dart';

/// Simulated Music app: reports the song it was last told to play.
class SimMusic implements MusicAppTransport {
  final played = <String>[];
  final calls = <String>[];
  final _polls = StreamController<MusicAppPoll>.broadcast(sync: true);
  String? current;
  String state = 'stopped';
  int posS = 0;

  /// Report the new song before the play command returns, as the real
  /// Music app's poll often does.
  bool confirmImmediately = false;

  void tick() => _polls.add(MusicAppPoll(
        state: state,
        id: state == 'stopped' ? null : current,
        position: Duration(seconds: posS),
        duration: const Duration(seconds: 200),
      ));

  @override
  Future<void> play(String id, Duration position) async {
    played.add(id);
    calls.add('play:$id');
    current = id;
    state = 'playing';
    posS = position.inSeconds;
    if (confirmImmediately) tick();
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    state = state == 'stopped' ? state : 'paused';
  }

  @override
  Future<void> resume() async {
    calls.add('resume');
    state = current == null ? state : 'playing';
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    state = 'stopped';
  }
  @override
  Future<void> seek(Duration position) async => posS = position.inSeconds;
  @override
  Stream<MusicAppPoll> get polls => _polls.stream;
}

void main() {
  late TestLibrary lib;
  late SimMusic music;
  late PlaybackController c;

  setUp(() async {
    lib = await TestLibrary.create();
    seed(lib, 6, albums: 1, artists: 1);
    // Make every song a Music-app song: musicapp://library/<hex of its id + 0xa0>.
    lib.db.executeSync(
        "UPDATE tracks SET source = 'music_app', uri = 'musicapp://library/a' || id, path = NULL");
    await lib.library.refreshDerived(hideDuplicates: true);
    music = SimMusic();
    final router = RoutingEngine(
      primary: FakeEngine(),
      route: (uri) => uri.scheme == musicAppScheme ? 1 : 0,
      others: [() => MusicAppEngine(transport: music)],
    );
    c = PlaybackController(
      engine: router,
      library: lib.library,
      userData: lib.userData,
      settings: SettingsRepository(lib.db),
      isPlayable: (_) => true,
    );
    await c.init(initial: const AppSettings(resumePlayback: false));
  });
  tearDown(() async => lib.dispose());

  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await pumpEventQueue();
      music.tick();
    }
    await pumpEventQueue();
  }

  test('Next and Previous keep working on Apple Music songs', () async {
    await c.playQuery(const AllSongsQuery());
    await settle();
    final first = music.played.last;
    final order = <String>[first];
    for (var i = 0; i < 4; i++) {
      music.posS = 20;
      await c.next();
      await settle();
      expect(music.played.last, isNot(order.last), reason: 'Next #${i + 1} must start another song');
      order.add(music.played.last);
      expect(c.state.value.playing, isTrue);
    }
    for (var i = 0; i < 3; i++) {
      music.posS = 1; // under 3 s: go to the previous song
      await c.previous();
      await settle();
      expect(music.played.last, order[order.length - 2 - i], reason: 'Previous #${i + 1}');
    }
  });

  test('Next keeps moving when Music confirms a song straight away', () async {
    music.confirmImmediately = true;
    await c.playQuery(const AllSongsQuery());
    await settle();
    final order = <String>[music.played.last];
    for (var i = 0; i < 4; i++) {
      await c.next();
      await settle();
      expect(music.played.last, isNot(order.last), reason: 'Next #${i + 1}; played ${music.played}');
      order.add(music.played.last);
    }
    for (var i = 0; i < 3; i++) {
      music.posS = 1;
      await c.previous();
      await settle();
      expect(music.played.last, order[order.length - 2 - i], reason: 'Previous #${i + 1}; played ${music.played}');
    }
  });

  test('Next while paused moves the queue each time', () async {
    await c.playQuery(const AllSongsQuery());
    await settle();
    final first = c.state.value.track!.title;
    await c.pause();
    await settle();
    await c.next();
    await settle();
    final second = c.state.value.track!.title;
    await c.next();
    await settle();
    final third = c.state.value.track!.title;
    expect({first, second, third}.length, 3, reason: '$first, $second, $third');
    await c.play();
    await settle();
    expect(music.played.toSet().length, 2, reason: 'plays the third song: ${music.played}');
  });

  // Music must play exactly the song Wheelhouse shows as current.
  String shownId() => 'a${c.state.value.track!.id}';

  test('turning Shuffle on follows the shuffled order', () async {
    seed(lib, 30, albums: 1, artists: 1);
    lib.db.executeSync(
        "UPDATE tracks SET source = 'music_app', uri = 'musicapp://library/a' || id, path = NULL");
    await lib.library.refreshDerived(hideDuplicates: true);
    await c.playQuery(const AllSongsQuery());
    await settle();
    await c.setShuffle(true);
    await settle();
    for (var i = 0; i < 6; i++) {
      await c.next();
      await settle();
      expect(music.played.last, shownId(), reason: 'Next #${i + 1} after Shuffle on; played ${music.played}');
    }
    await c.setShuffle(false);
    await settle();
    for (var i = 0; i < 3; i++) {
      await c.next();
      await settle();
      expect(music.played.last, shownId(), reason: 'Next #${i + 1} after Shuffle off; played ${music.played}');
    }
  });

  test('Shuffle Songs plays and skips in the shuffled order', () async {
    await c.shuffleAll();
    await settle();
    expect(music.played.last, shownId());
    for (var i = 0; i < 4; i++) {
      await c.next();
      await settle();
      expect(music.played.last, shownId(), reason: 'Next #${i + 1}; played ${music.played}');
    }
  });

  test('Pause right after Next, repeated, always reaches Music', () async {
    final slow = SlowMusic();
    final router = RoutingEngine(
      primary: FakeEngine(),
      route: (uri) => uri.scheme == musicAppScheme ? 1 : 0,
      others: [() => MusicAppEngine(transport: slow)],
    );
    final pc = PlaybackController(
      engine: router,
      library: lib.library,
      userData: lib.userData,
      settings: SettingsRepository(lib.db),
      isPlayable: (_) => true,
    );
    await pc.init(initial: const AppSettings(resumePlayback: false));
    Future<void> wait([int ms = 700]) => Future<void>.delayed(Duration(milliseconds: ms));
    await pc.playQuery(const AllSongsQuery());
    await wait();
    for (var round = 1; round <= 4; round++) {
      if (!pc.state.value.playing) {
        unawaited(pc.play());
        await wait();
      }
      slow.calls.clear();
      unawaited(pc.next());
      await wait(150);
      unawaited(pc.pause());
      await wait();
      expect(slow.calls.where((c) => c.startsWith('play:')).length, 1, reason: 'round $round: ${slow.calls}');
      expect(slow.calls.last, 'pause', reason: 'round $round: ${slow.calls}');
      expect(slow.state, isNot('playing'), reason: 'round $round');
      expect(pc.state.value.playing, isFalse);
    }
    slow.dispose();
  });

  test('with real timing, repeated Next and Previous keep moving', () async {
    final slow = SlowMusic();
    final router = RoutingEngine(
      primary: FakeEngine(),
      route: (uri) => uri.scheme == musicAppScheme ? 1 : 0,
      others: [() => MusicAppEngine(transport: slow)],
    );
    final pc = PlaybackController(
      engine: router,
      library: lib.library,
      userData: lib.userData,
      settings: SettingsRepository(lib.db),
      isPlayable: (_) => true,
    );
    await pc.init(initial: const AppSettings(resumePlayback: false));
    Future<void> wait() => Future<void>.delayed(const Duration(milliseconds: 700));
    await pc.playQuery(const AllSongsQuery());
    await wait();
    final seen = <String?>[slow.current];
    for (var i = 0; i < 4; i++) {
      await pc.next();
      await wait();
      expect(slow.current, isNot(seen.last), reason: 'Next #${i + 1}; played so far ${slow.played}');
      seen.add(slow.current);
    }
    for (var i = 0; i < 3; i++) {
      slow.posS = 1;
      await pc.previous();
      await wait();
      expect(slow.current, seen[seen.length - 2 - i], reason: 'Previous #${i + 1}; played ${slow.played}');
    }
    slow.dispose();
  });

  test('after a song ends by itself, Next keeps moving', () async {
    final slow = SlowMusic();
    final router = RoutingEngine(
      primary: FakeEngine(),
      route: (uri) => uri.scheme == musicAppScheme ? 1 : 0,
      others: [() => MusicAppEngine(transport: slow)],
    );
    final pc = PlaybackController(
      engine: router,
      library: lib.library,
      userData: lib.userData,
      settings: SettingsRepository(lib.db),
      isPlayable: (_) => true,
    );
    await pc.init(initial: const AppSettings(resumePlayback: false));
    Future<void> wait() => Future<void>.delayed(const Duration(milliseconds: 700));
    await pc.playQuery(const AllSongsQuery());
    await wait();
    // The song reaches its end; Music carries on into a song of its own.
    slow.posS = 199;
    await wait();
    slow.current = 'zz';
    slow.posS = 0;
    await wait();
    final seen = <String?>[slow.current];
    expect(slow.played.length, 2, reason: 'Wheelhouse took over with its next song: ${slow.played}');
    for (var i = 0; i < 3; i++) {
      await pc.next();
      await wait();
      expect(slow.current, isNot(seen.last), reason: 'Next #${i + 1}; played ${slow.played}');
      seen.add(slow.current);
    }
    slow.dispose();
  });
}

/// Like [SimMusic] but with real delays: commands take time and Music is
/// polled on a timer, as in the app.
class SlowMusic extends SimMusic {
  Timer? _timer;
  void startPolling() => _timer ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
        tick();
      });
  void dispose() => _timer?.cancel();

  @override
  Future<void> play(String id, Duration position) async {
    played.add(id);
    calls.add('play:$id');
    startPolling();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    current = id;
    state = 'playing';
    posS = position.inSeconds;
  }

  @override
  Future<void> pause() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await super.pause();
  }

  @override
  Future<void> resume() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await super.resume();
  }
}

