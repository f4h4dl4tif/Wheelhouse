import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/data/models/app_settings.dart';
import 'package:wheelhouse/playback/play_queue.dart';

void main() {
  PlayQueue q0() => PlayQueue(random: Random(42));

  test('linear navigation with repeat modes', () {
    final q = q0()..load([1, 2, 3], startIndex: 1);
    expect(q.currentId, 2);
    expect(q.advance(RepeatMode.off), 3);
    expect(q.advance(RepeatMode.off), isNull);
    expect(q.currentId, 3, reason: 'cursor stays on the last track at the end');
    expect(q.advance(RepeatMode.all), 1);
    expect(q.previous(RepeatMode.off), isNull);
    expect(q.previous(RepeatMode.all), 3);
  });

  test('shuffle keeps the current track first and is reversible', () {
    final q = q0()..load(List.generate(50, (i) => i), startIndex: 10);
    q.setShuffle(true);
    expect(q.currentId, 10);
    expect(q.position, 0);
    expect(q.playOrderIds.toSet(), Set.of(List.generate(50, (i) => i)));
    expect(q.playOrderIds, isNot(List.generate(50, (i) => i)));
    q.advance(RepeatMode.off);
    final now = q.currentId;
    q.setShuffle(false);
    expect(q.currentId, now);
    expect(q.position, now, reason: 'linear position equals the id here');
  });

  test('play next inserts after current in both orders', () {
    final q = q0()..load([1, 2, 3, 4]);
    q.setShuffle(true);
    q.playNext([99, 98]);
    expect(q.upcoming(2, RepeatMode.off).map((e) => e.trackId), [99, 98]);
    q.setShuffle(false);
    expect(q.playOrderIds.sublist(0, 3), [1, 99, 98]);
  });

  test('append and duplicate entries', () {
    final q = q0()..load([1]);
    q.append([1, 2]);
    expect(q.playOrderIds, [1, 1, 2]);
    expect(q.advance(RepeatMode.off), 1);
    expect(q.position, 1);
  });

  test('removing entries keeps the cursor sensible', () {
    final q = q0()..load([1, 2, 3, 4], startIndex: 2);
    q.removeAt(0);
    expect(q.currentId, 3);
    expect(q.position, 1);
    q.removeAt(1); // remove current → next becomes current
    expect(q.currentId, 4);
    q.removeAt(1); // remove last (current) → cursor clamps back
    expect(q.currentId, 2);
    q.removeTrack(2);
    expect(q.isEmpty, isTrue);
    expect(q.currentId, isNull);
  });

  test('upcoming wraps for repeat all without repeating the current', () {
    final q = q0()..load([1, 2, 3], startIndex: 2);
    expect(q.upcoming(5, RepeatMode.off), isEmpty);
    expect(q.upcoming(5, RepeatMode.all).map((e) => e.trackId), [1, 2]);
  });

  test('persistence round trip preserves shuffle order and cursor', () {
    final q = q0()..load(List.generate(20, (i) => i * 10), startIndex: 5, shuffle: true);
    q.advance(RepeatMode.off);
    q.advance(RepeatMode.off);
    final json = q.toJson();
    final r = PlayQueue()..restore(json);
    expect(r.playOrderIds, q.playOrderIds);
    expect(r.currentId, q.currentId);
    expect(r.isShuffled, isTrue);
    r.setShuffle(false);
    expect(r.playOrderIds, List.generate(20, (i) => i * 10));
  });

  test('restore tolerates malformed data', () {
    final q = PlayQueue()..restore({'ids': [1, 2], 'shuffle': [0], 'pos': 99});
    expect(q.isShuffled, isFalse);
    expect(q.currentId, 2);
    final empty = PlayQueue()..restore({});
    expect(empty.isEmpty, isTrue);
  });

  test('100k queue operations are fast', () {
    final q = q0();
    final sw = Stopwatch()..start();
    q.load(List.generate(100000, (i) => i), startIndex: 50000, shuffle: true);
    q.playNext([1, 2, 3]);
    q.setShuffle(false);
    q.toJson();
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('a Shuffle command starts on a random song; a chosen song stays first', () {
    final ids = List<int>.generate(50, (i) => i);
    final firsts = <int>{};
    for (var seed = 0; seed < 20; seed++) {
      final q = PlayQueue(random: Random(seed))..load(ids, shuffle: true);
      firsts.add(q.currentId!);
      expect(q.playOrderIds.toSet().length, 50, reason: 'every song once');
    }
    expect(firsts.length, greaterThan(5), reason: 'not always the first song: $firsts');
    final chosen = PlayQueue(random: Random(1))..load(ids, startIndex: 7, shuffle: true);
    expect(chosen.currentId, 7);
    final plain = PlayQueue(random: Random(1))..load(ids);
    expect(plain.currentId, 0);
  });
}
