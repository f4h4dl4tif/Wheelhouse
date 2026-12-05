import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/playback/audio_engine.dart';
import 'package:wheelhouse/playback/music_app_engine.dart';

class FakeTransport implements MusicAppTransport {
  final calls = <String>[];
  final _polls = StreamController<MusicAppPoll>.broadcast(sync: true);
  PlatformException? failPlay;

  void poll(String state, {String? id, int posS = 0, int durS = 200}) => _polls.add(MusicAppPoll(
        state: state,
        id: id,
        position: Duration(seconds: posS),
        duration: Duration(seconds: durS),
      ));

  @override
  Future<void> play(String id, Duration position) async {
    calls.add('play:$id@${position.inSeconds}');
    if (failPlay != null) throw failPlay!;
  }

  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> resume() async => calls.add('resume');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> seek(Duration position) async => calls.add('seek:${position.inSeconds}');
  @override
  Stream<MusicAppPoll> get polls => _polls.stream;
}

EngineItem item(String id, int key) => EngineItem(key: key, uri: musicAppUri(id), title: id);

void main() {
  late FakeTransport t;
  late MusicAppEngine e;
  late List<EngineStatus> statuses;
  late List<EngineFailure> failures;

  setUp(() {
    t = FakeTransport();
    e = MusicAppEngine(transport: t, startTimeout: const Duration(milliseconds: 50));
    statuses = [];
    failures = [];
    e.status.listen(statuses.add);
    e.failures.listen(failures.add);
  });

  test('load waits for play; Music is told to play the song once', () async {
    await e.load([item('a1', 1), item('b2', 2)], position: const Duration(seconds: 7));
    expect(t.calls, isEmpty, reason: 'loading must not start playback');
    expect(e.currentStatus.processing, EngineProcessing.ready);
    await e.play();
    expect(t.calls, ['play:a1@7']);
    expect(e.currentStatus.processing, EngineProcessing.loading);
    t.poll('playing', id: 'a1', posS: 8);
    expect(e.currentStatus, const EngineStatus(playing: true, processing: EngineProcessing.ready, windowIndex: 0));
    expect(e.currentPosition, const Duration(seconds: 8));
  });

  test('the end of a song plays the next one, then completes', () async {
    await e.load([item('a1', 1), item('b2', 2)]);
    await e.play();
    t.poll('playing', id: 'a1', posS: 198);
    t.poll('stopped'); // "play once" finished
    await pumpEventQueue();
    expect(t.calls.last, 'play:b2@0');
    expect(e.currentStatus.windowIndex, 1);
    t.poll('playing', id: 'b2', posS: 199);
    t.poll('stopped');
    await pumpEventQueue();
    expect(e.currentStatus.processing, EngineProcessing.completed);
    expect(e.currentStatus.playing, isFalse);
  });

  test('a stop well before the end is a pause from Music, not a song end', () async {
    await e.load([item('a1', 1), item('b2', 2)]);
    await e.play();
    t.poll('playing', id: 'a1', posS: 30);
    t.poll('stopped');
    await pumpEventQueue();
    expect(t.calls, ['play:a1@0'], reason: 'no advance');
    expect(e.currentStatus.playing, isFalse);
    expect(e.currentStatus.windowIndex, 0);
  });

  test('pause, resume and seek go to Music once it is playing', () async {
    await e.load([item('a1', 1)]);
    await e.seek(const Duration(seconds: 12)); // before starting: remembered
    await e.play();
    t.poll('playing', id: 'a1', posS: 12);
    await e.pause();
    await e.play();
    await e.seek(const Duration(seconds: 40));
    expect(t.calls, ['play:a1@12', 'pause', 'resume', 'seek:40']);
  });

  test('repeat one replays the same song', () async {
    await e.load([item('a1', 1), item('b2', 2)]);
    await e.setRepeatOne(true);
    await e.play();
    t.poll('playing', id: 'a1', posS: 199);
    t.poll('stopped');
    await pumpEventQueue();
    expect(t.calls, ['play:a1@0', 'play:a1@0']);
    expect(e.currentStatus.windowIndex, 0);
  });

  test('skip, removeFirst and append keep the window consistent', () async {
    await e.load([item('a1', 1), item('b2', 2), item('c3', 3)]);
    await e.play();
    t.poll('playing', id: 'a1', posS: 5);
    await e.skipToWindowIndex(2);
    expect(t.calls.last, 'play:c3@0');
    await e.removeFirst(2);
    expect(e.currentStatus.windowIndex, 0);
    await e.append([item('d4', 4)]);
    t.poll('playing', id: 'c3', posS: 199);
    t.poll('stopped');
    await pumpEventQueue();
    expect(t.calls.last, 'play:d4@0');
  });

  test('refused Automation access and missing songs are reported', () async {
    await e.load([item('a1', 1)]);
    t.failPlay = PlatformException(code: 'denied');
    await e.play();
    expect(failures.single.message, contains('Automation'));
    expect(e.currentStatus.playing, isFalse);

    t.failPlay = null;
    await e.load([item('zz', 9)]);
    await e.play();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    t.poll('stopped'); // Music never reports the song
    expect(failures.last.message, 'Music did not start this song');
  });

  test('pausing while Music is still loading the song is not a failure', () async {
    await e.load([item('a1', 1)]);
    await e.play();
    await e.pause(); // before Music has reported the song
    await Future<void>.delayed(const Duration(milliseconds: 80)); // past startTimeout
    t.poll('paused', id: 'a1', posS: 0);
    expect(failures, isEmpty);
    expect(t.calls, ['play:a1@0', 'pause']);
    await e.play();
    expect(t.calls.last, 'resume');
  });

  test('Music still playing just after a pause does not flip Wheelhouse back', () async {
    await e.load([item('a1', 1)]);
    await e.play();
    t.poll('playing', id: 'a1', posS: 1);
    await e.pause();
    t.poll('playing', id: 'a1', posS: 2); // Music ignored the pause (native side repeats it)
    expect(e.currentStatus.playing, isFalse);
    t.poll('paused', id: 'a1', posS: 2);
    expect(e.currentStatus.playing, isFalse);
    await e.play();
    t.poll('playing', id: 'a1', posS: 3);
    expect(e.currentStatus.playing, isTrue, reason: 'resuming clears the grace period');
  });

  test('a song that starts playing long after a pause is paused again', () async {
    await e.load([item('a1', 1)]);
    await e.play();
    await e.pause(); // still loading: Music ignores this pause
    t.calls.clear();
    t.poll('paused', id: 'a1', posS: 0); // loading reports prove nothing
    // Well past the native side's few seconds of repeating, Music starts.
    t.poll('playing', id: 'a1', posS: 0);
    expect(t.calls, ['pause'], reason: 'Wheelhouse pauses it again');
    expect(e.currentStatus.playing, isFalse);
    t.poll('playing', id: 'a1', posS: 1); // within a second: not repeated yet
    expect(t.calls, ['pause']);
    t.poll('paused', id: 'a1', posS: 1); // Music obeyed: the hold ends
    t.calls.clear();
    t.poll('playing', id: 'a1', posS: 2); // the user resumed it in Music
    expect(t.calls, isEmpty, reason: "the user's own choice in Music is left alone");
    expect(e.currentStatus.playing, isTrue);
  });

  test('after a confirmed pause, resuming in Music is left alone', () async {
    await e.load([item('a1', 1)]);
    await e.play();
    t.poll('playing', id: 'a1', posS: 5);
    await e.pause();
    t.poll('paused', id: 'a1', posS: 5);
    t.calls.clear();
    t.poll('playing', id: 'a1', posS: 6);
    expect(t.calls, isEmpty);
    expect(e.currentStatus.playing, isTrue);
  });

  test('another song started in Music after a pause is not stopped', () async {
    await e.load([item('a1', 1)]);
    await e.play();
    await e.pause();
    t.calls.clear();
    t.poll('playing', id: 'zz', posS: 0);
    expect(t.calls, isEmpty);
    t.poll('playing', id: 'a1', posS: 0);
    expect(t.calls, isEmpty, reason: 'the hold ended when the user took over Music');
  });

  test('a held pause expires', () async {
    e = MusicAppEngine(transport: t, haltHold: Duration.zero);
    await e.load([item('a1', 1)]);
    await e.play();
    await e.pause();
    t.calls.clear();
    t.poll('playing', id: 'a1', posS: 0);
    expect(t.calls, isEmpty);
  });

  test('handing over keeps Music quiet if it starts the song late', () async {
    await e.load([item('a1', 1)]);
    await e.play();
    await e.stop();
    t.calls.clear();
    t.poll('playing', id: 'a1', posS: 0);
    expect(t.calls, ['pause']);
  });

  test('handing over silences Music even before this engine started a song', () async {
    // Music may still be playing from before (e.g. Wheelhouse was restarted).
    await e.load([item('a1', 1)], position: const Duration(seconds: 30));
    await e.stop();
    expect(t.calls, ['stop']);
    await e.load([item('b2', 2)]);
    await e.pause();
    expect(t.calls.last, 'pause');
  });

  test('URIs round-trip', () {
    expect(musicAppUri('806b7a856b60238').toString(), 'musicapp://library/806b7a856b60238');
    expect(musicAppId(Uri.parse('musicapp://library/ABC')), 'abc');
    expect(musicAppId(Uri.file('/m/a.mp3')), isNull);
  });
}
