import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/data/models/app_settings.dart';
import 'package:wheelhouse/data/queries.dart';
import 'package:wheelhouse/data/repositories/settings_repository.dart';
import 'package:wheelhouse/playback/audio_engine.dart';
import 'package:wheelhouse/playback/playback_controller.dart';
import 'package:wheelhouse/playback/routing_engine.dart';
import 'package:wheelhouse/playback/system_music_engine.dart';

import '../data/repositories_test.dart' show seed;
import '../support/fake_engine.dart';
import '../support/test_library.dart';

void main() {
  group('with the playback controller', () {
    late TestLibrary lib;
    late FakeEngine a; // files
    late FakeEngine b; // "system player": songs 2 and 3
    late RoutingEngine router;
    late PlaybackController c;
    var bCreated = 0;

    String title(int i) => 'Song ${i.toString().padLeft(5, '0')}';
    List<String?> titles(FakeEngine e) => e.window.map((w) => w.title).toList();

    setUp(() async {
      lib = await TestLibrary.create();
      seed(lib, 6, albums: 1, artists: 1);
      await lib.library.refreshDerived(hideDuplicates: true);
      a = FakeEngine();
      b = FakeEngine();
      bCreated = 0;
      router = RoutingEngine(
        primary: a,
        route: (uri) => const {'2.mp3', '3.mp3'}.contains(uri.pathSegments.last) ? 1 : 0,
        others: [
          () {
            bCreated++;
            return b;
          },
        ],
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

    test('runs of each route play on their own engine, handing over at run ends', () async {
      await c.playQuery(const AllSongsQuery());
      // Window 0,1,2: only the file run 0,1 is loaded; B is created lazily.
      expect(titles(a), [title(0), title(1)]);
      expect(bCreated, 0);
      expect(a.playing, isTrue);

      a.autoAdvance(); // gapless inside the run
      await pumpEventQueue();
      expect(c.state.value.track!.title, title(1));
      expect(titles(a), [title(1)], reason: 'songs 2 and 3 belong to B');

      a.finishLast(); // end of the file run: hand over to B
      await pumpEventQueue();
      expect(bCreated, 1);
      expect(c.state.value.track!.title, title(2));
      expect(titles(b), [title(2), title(3)]);
      expect(b.playing, isTrue, reason: 'keeps playing across the hand-over');
      expect(a.processing, EngineProcessing.idle, reason: 'the previous engine is stopped');
      expect(c.state.value.playing, isTrue);

      b.autoAdvance();
      await pumpEventQueue();
      expect(c.state.value.track!.title, title(3));
      b.finishLast(); // back to the file engine for 4, 5
      await pumpEventQueue();
      expect(c.state.value.track!.title, title(4));
      expect(titles(a), [title(4), title(5)]);
      expect(a.playing, isTrue);
      // The finished songs were counted as completed plays.
      final ids = await lib.library.ids(const AllSongsQuery());
      for (final i in [0, 1, 2, 3]) {
        expect((await lib.library.track(ids[i]))!.playCount, 1, reason: title(i));
      }
    });

    test('next across a route boundary loads the other engine', () async {
      await c.playQuery(const AllSongsQuery(), startIndex: 1);
      expect(titles(a), [title(1)]);
      await c.next();
      await pumpEventQueue();
      expect(c.state.value.track!.title, title(2));
      expect(titles(b), [title(2), title(3)]);
      expect(b.playing, isTrue);
      await c.previous();
      await pumpEventQueue();
      expect(c.state.value.track!.title, title(1));
      expect(a.window.first.title, title(1));
    });

    test('repeated next and previous across route boundaries keep moving', () async {
      await c.playQuery(const AllSongsQuery());
      for (var i = 1; i <= 5; i++) {
        await c.next();
        await pumpEventQueue();
        expect(c.state.value.track!.title, title(i), reason: 'next #$i');
        expect(router.currentStatus.windowIndex, 0, reason: 'next #$i');
      }
      for (var i = 4; i >= 0; i--) {
        await c.previous();
        await pumpEventQueue();
        expect(c.state.value.track!.title, title(i), reason: 'previous to $i');
      }
      for (var i = 1; i <= 5; i++) {
        await c.next();
        await pumpEventQueue();
        expect(c.state.value.track!.title, title(i), reason: 'second pass next #$i');
      }
    });

    test('rapid next presses without waiting keep moving', () async {
      await c.playQuery(const AllSongsQuery());
      for (var i = 1; i <= 5; i++) {
        unawaited(c.next());
      }
      await pumpEventQueue();
      await pumpEventQueue();
      expect(c.state.value.track!.title, title(5));
      final active = [a, b].firstWhere((e) => e.playing);
      expect(active.window.first.title, title(5));
    });

    test('the end of the last run completes the queue', () async {
      await c.playQuery(const AllSongsQuery(), startIndex: 5);
      a.finishLast();
      await pumpEventQueue();
      expect(c.state.value.playing, isFalse);
      expect(bCreated, 0);
    });

    test('pause, volume and repeat-one reach the right engines', () async {
      await c.playQuery(const AllSongsQuery(), startIndex: 2);
      expect(titles(b), [title(2), title(3)]);
      expect(a.processing, EngineProcessing.idle);
      await c.pause();
      expect(b.playing, isFalse);
      await c.setVolume(0.4);
      expect((a.volume, b.volume), (0.4, 0.4));
      await c.cycleRepeat(); // all
      await c.cycleRepeat(); // one
      expect((a.repeatOne, b.repeatOne), (true, true));
    });
  });

  test('DSP and capabilities come from the primary engine', () async {
    final a = FakeEngine();
    final r = RoutingEngine(primary: a, route: (_) => 0);
    await r.setCrossfade(const Duration(seconds: 6));
    expect(a.crossfade, const Duration(seconds: 6));
    expect(r.name, a.name);
    expect(r.supportsCrossfade, isTrue);
    await r.dispose();
    expect(a.disposed, isTrue);
  });

  test('Apple Music library URIs round-trip', () {
    final u = appleMusicUri('1234567890123');
    expect(u.toString(), 'applemusic://library/1234567890123');
    expect(appleMusicId(Uri.parse('applemusic://library/42')), '42');
    expect(appleMusicId(Uri.file('/music/42.mp3')), isNull);
  });
}
