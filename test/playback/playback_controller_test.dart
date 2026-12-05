import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/data/models/app_settings.dart';
import 'package:wheelhouse/data/queries.dart';
import 'package:wheelhouse/data/repositories/settings_repository.dart';
import 'package:wheelhouse/playback/playback_controller.dart';

import '../data/repositories_test.dart' show seed;
import '../support/fake_engine.dart';
import '../support/test_library.dart';

void main() {
  late TestLibrary lib;
  late FakeEngine engine;
  late PlaybackController c;
  late List<int> ids;
  final missing = <int>{};

  Future<PlaybackController> make({AppSettings settings = const AppSettings(resumePlayback: false)}) async {
    final ctrl = PlaybackController(
      engine: engine,
      library: lib.library,
      userData: lib.userData,
      settings: SettingsRepository(lib.db),
      isPlayable: (t) => !missing.contains(t.id),
    );
    await ctrl.init(initial: settings);
    return ctrl;
  }

  setUp(() async {
    lib = await TestLibrary.create();
    seed(lib, 6, albums: 1, artists: 1);
    await lib.library.refreshDerived(hideDuplicates: true);
    ids = await lib.library.ids(const AllSongsQuery());
    engine = FakeEngine();
    missing.clear();
    c = await make();
  });
  tearDown(() async => lib.dispose());

  String title(int i) => 'Song ${i.toString().padLeft(5, '0')}';

  test('playing a list loads the current track plus lookahead', () async {
    await c.playQuery(const AllSongsQuery(), startIndex: 1);
    expect(engine.calls.last, 'load:${title(1)},${title(2)},${title(3)}');
    expect(engine.playing, isTrue);
    expect(c.state.value.track!.title, title(1));
    expect(c.state.value.queueIndex, 1);
    expect(c.state.value.queueLength, 6);
    expect(c.state.value.playing, isTrue);
  });

  test('gapless auto-advance slides the window without reloading', () async {
    await c.playQuery(const AllSongsQuery());
    engine.calls.clear();
    engine.autoAdvance();
    await pumpEventQueue();
    expect(c.state.value.track!.title, title(1));
    expect(engine.calls, ['removeFirst:1', 'truncate', 'append:${title(2)},${title(3)}']);
    expect(engine.window.map((e) => e.title), [title(1), title(2), title(3)]);
    // The finished track counted as a completed play.
    expect((await lib.library.track(ids[0]))!.playCount, 1);
  });

  test('next uses the preloaded item; previous restarts after 3 s', () async {
    await c.playQuery(const AllSongsQuery());
    await c.next();
    await pumpEventQueue();
    expect(engine.calls, contains('skip:1'));
    expect(c.state.value.track!.title, title(1));

    engine.pos = const Duration(seconds: 10);
    await c.previous();
    expect(c.state.value.track!.title, title(1), reason: 'restart, not go back');
    engine.pos = const Duration(seconds: 1);
    await c.previous();
    expect(c.state.value.track!.title, title(0));
  });

  for (final late in [false, true]) {
    test('next and previous keep following, ${late ? 'with late' : 'with prompt'} engine reports', () async {
      engine.lateSkipReports = late;
      await c.playQuery(const AllSongsQuery());
      Future<void> settle() async {
        await pumpEventQueue();
        await Future<void>.delayed(Duration.zero);
        await pumpEventQueue();
      }

      for (var i = 1; i <= 5; i++) {
        await c.next();
        await settle();
        expect(c.state.value.track!.title, title(i), reason: 'next #$i');
        expect(engine.window[engine.index].title, title(i), reason: 'engine on next #$i');
      }
      for (var i = 4; i >= 2; i--) {
        await c.previous();
        await settle();
        expect(c.state.value.track!.title, title(i), reason: 'previous to $i');
        expect(engine.window[engine.index].title, title(i));
      }
      // Quick presses, without waiting for each one.
      for (var i = 0; i < 3; i++) {
        unawaited(c.next());
      }
      await settle();
      await settle();
      expect(c.state.value.track!.title, title(5));
      expect(engine.window[engine.index].title, title(5));
    });
  }

  test('missing files are skipped and reported', () async {
    missing.add(ids[0]);
    await c.playQuery(const AllSongsQuery());
    expect(c.state.value.track!.title, title(1));
    expect(c.state.value.message, contains(title(0)));
    expect(c.state.value.queueLength, 5);
    expect((await lib.library.track(ids[0]))!.isAvailable, isFalse);
  });

  test('decoder failure on the current item marks it and moves on', () async {
    final first = (await lib.library.track(ids[0]))!;
    engine.failingUris.add(Uri.file(first.path!).toString());
    await c.playQuery(const AllSongsQuery());
    await pumpEventQueue();
    expect(c.state.value.track!.title, title(1));
    expect((await lib.library.track(ids[0]))!.unavailableReason, 'unsupported');
  });

  test('end of queue stops; repeat all wraps', () async {
    await c.playQuery(const AllSongsQuery(), startIndex: 5);
    engine.finishLast();
    await pumpEventQueue();
    expect(c.state.value.playing, isFalse);
    expect(c.state.value.track!.title, title(5));

    await c.setRepeat(RepeatMode.all);
    expect(engine.window.map((e) => e.title), [title(5), title(0), title(1)]);
    await c.play();
    engine.autoAdvance();
    await pumpEventQueue();
    expect(c.state.value.track!.title, title(0));
  });

  test('repeat one loops in the engine and next still skips', () async {
    await c.playQuery(const AllSongsQuery());
    await c.setRepeat(RepeatMode.one);
    expect(engine.repeatOne, isTrue);
    await c.next();
    await pumpEventQueue();
    expect(c.state.value.track!.title, title(1));
  });

  test('play next and shuffle resync upcoming without interrupting', () async {
    await c.playQuery(const AllSongsQuery());
    engine.calls.clear();
    await c.playNext([ids[4]]);
    expect(engine.calls.where((e) => e.startsWith('load')), isEmpty);
    expect(engine.window[1].title, title(4));
    await c.setShuffle(true);
    expect(c.state.value.track!.title, title(0));
    expect(engine.calls.where((e) => e.startsWith('load')), isEmpty);
  });

  test('plays are counted after half the track; short skips are counted', () async {
    await c.playQuery(const AllSongsQuery());
    engine.reportDuration(const Duration(seconds: 10));
    for (var ms = 0; ms <= 6000; ms += 500) {
      engine.tick(Duration(milliseconds: ms));
    }
    await pumpEventQueue();
    expect((await lib.library.track(ids[0]))!.playCount, 1);

    await c.next(); // now on track 1
    await pumpEventQueue();
    engine.tick(const Duration(milliseconds: 500));
    engine.tick(const Duration(milliseconds: 1000));
    await c.next();
    await pumpEventQueue();
    final skips = lib.db.selectSync('SELECT skip_count FROM tracks WHERE id = ?', [ids[1]]);
    expect(skips[0].int_('skip_count'), 1);
  });

  test('ratings and favourites update the current track', () async {
    await c.playQuery(const AllSongsQuery());
    await c.setRating(4);
    await c.toggleFavorite();
    expect(c.state.value.track!.rating, 4);
    expect(c.state.value.track!.isFavorite, isTrue);
    expect(await lib.userData.rating(ids[0]), 4);
  });

  test('resume restores queue and position without auto-playing', () async {
    await c.playQuery(const AllSongsQuery(), startIndex: 2);
    engine.pos = const Duration(seconds: 42);
    await c.persist();

    final engine2 = FakeEngine();
    engine = engine2;
    final c2 = await make(settings: const AppSettings(resumePlayback: true));
    expect(c2.state.value.track!.title, title(2));
    expect(engine2.pos, const Duration(seconds: 42));
    expect(engine2.playing, isFalse);
  });

  test('volume is clamped', () async {
    await c.setVolume(3);
    expect(engine.volume, 1);
    await c.setVolume(-1);
    expect(c.state.value.volume, 0);
  });

  test('hot-swapping the engine keeps track and position', () async {
    await c.playQuery(const AllSongsQuery(), startIndex: 3);
    engine.pos = const Duration(seconds: 27);
    final old = engine;
    final next = FakeEngine();
    await c.replaceEngine(next);
    expect(old.disposed, isTrue);
    expect(next.calls.single, startsWith('load:${title(3)}'));
    expect(next.pos, const Duration(seconds: 27));
    expect(next.playing, isTrue);
    expect(c.state.value.track!.title, title(3));
    // Events from the new engine drive the controller.
    next.autoAdvance();
    await pumpEventQueue();
    expect(c.state.value.track!.title, title(4));
  });

  test('ducking lowers volume without changing the user setting', () async {
    await c.setVolume(0.8);
    await c.setDucked(true);
    expect(engine.volume, closeTo(0.24, 1e-9));
    expect(c.state.value.volume, 0.8);
    await c.setDucked(false);
    expect(engine.volume, 0.8);
  });

  test('audio focus is requested before playback starts', () async {
    var requests = 0;
    c.beforePlay = () async {
      requests++;
      return true;
    };
    await c.playQuery(const AllSongsQuery());
    await c.pause();
    await c.play();
    expect(requests, 2);
  });
}
