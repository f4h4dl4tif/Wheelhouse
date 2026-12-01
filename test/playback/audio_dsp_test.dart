import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/playback/audio_focus.dart';
import 'package:wheelhouse/playback/equalizer.dart';
import 'package:wheelhouse/playback/mpv_audio_filters.dart';

class _Target implements FocusTarget {
  bool playing = true;
  bool ducked = false;
  int pauses = 0;
  int resumes = 0;
  @override
  bool get isPlaying => playing;
  @override
  Future<void> pauseForFocus() async {
    pauses++;
    playing = false;
  }

  @override
  Future<void> resumeAfterFocus() async {
    resumes++;
    playing = true;
  }

  @override
  Future<void> setDucked(bool d) async => ducked = d;
}

void main() {
  group('equalizer filter chain', () {
    test('flat or disabled produces no filter', () {
      expect(equalizerFilter(List.filled(10, 0)).af, '');
    });

    test('boosts get a matching pre-gain to prevent clipping', () {
      final f = equalizerFilter([6, 0, 0, 0, 0, 0, 0, 0, 0, -3]);
      expect(f.af, 'format=format=floatp,lavfi=[equalizer=f=31:width_type=o:width=1:g=6,'
          'equalizer=f=16000:width_type=o:width=1:g=-3]');
      expect(f.preGainDb, closeTo(-6, 0.15));
    });

    test('cuts only: no pre-gain; gains are clamped to ±12 dB', () {
      final f = equalizerFilter([0, 0, 0, 0, -20, 0, 0, 0, 0, 0]);
      expect(f.af, 'format=format=floatp,lavfi=[equalizer=f=500:width_type=o:width=1:g=-12]');
      expect(f.preGainDb, 0);
    });

    test('response model matches measured output of the bundled libmpv', () {
      // Measured with the app's own libmpv (PCM output, 44.1 kHz two-tone):
      // single 1 kHz −12 dB band → −12.00 dB at 1 kHz, −0.03 dB at 60 Hz;
      // Bass Booster → +8.09 dB at 60 Hz, +0.50 dB at 1 kHz.
      final cut = List<double>.filled(10, 0)..[5] = -12;
      expect(equalizerResponseDb(cut, 1000, sampleRate: 44100), closeTo(-12.0, 0.1));
      expect(equalizerResponseDb(cut, 60, sampleRate: 44100), closeTo(0, 0.1));
      final bass = [for (final f in universalEqBands) presetGainAt('bass_booster', f)];
      expect(equalizerResponseDb(bass, 60, sampleRate: 44100), closeTo(8.09, 0.3));
      expect(equalizerResponseDb(bass, 1000, sampleRate: 44100), closeTo(0.5, 0.3));
      // Overlap makes the true peak exceed the largest single band (+6 dB),
      // so the pre-gain must follow the peak to avoid clipping.
      expect(equalizerFilter(bass).preGainDb, lessThan(-7.5));
    });

    test('mpv cubic volume mapping', () {
      expect(mpvVolumeFor(1), 100);
      expect(mpvVolumeFor(0), 0);
      expect(mpvVolumeFor(0.125), closeTo(50, 1e-9)); // (0.5)^3 = 0.125
      expect(dbToAmplitude(-6), closeTo(0.501, 0.001));
    });

    test('presets interpolate on log frequency', () {
      expect(presetGainAt('bass_booster', 60), 6);
      expect(presetGainAt('bass_booster', 14000), 0);
      final mid = presetGainAt('bass_booster', 117.5); // between 60 and 230 Hz
      expect(mid, inExclusiveRange(4, 6));
      expect(presetGainAt('flat', 1000), 0);
    });

    test('custom 10-band gains map onto other band layouts', () {
      final gains = <double>[10, 8, 6, 4, 2, 0, -2, -4, -6, -8];
      expect(customGainAt(gains, 31), 10);
      expect(customGainAt(gains, 1000), 0);
      expect(customGainAt(gains, 60), closeTo(8, 0.2)); // a 5-band device's low band
      expect(customGainAt(<double>[1, 2], 100), 0, reason: 'wrong band count is ignored');
    });
  });

  group('crossfade', () {
    test('equal-power curve keeps total power constant', () {
      for (var t = 0.0; t <= 1.0; t += 0.1) {
        final g = crossfadeGains(t);
        expect(g.outgoing * g.outgoing + g.incoming * g.incoming, closeTo(1, 1e-9));
      }
      expect(crossfadeGains(0).incoming, 0);
      expect(crossfadeGains(1).outgoing, closeTo(0, 1e-9));
    });

    test('fade start respects track length', () {
      const s = Duration(seconds: 1);
      expect(crossfadeStart(s * 200, s * 6), s * 194);
      expect(crossfadeStart(s * 9, s * 6), s * 6, reason: 'capped at a third of the track');
      expect(crossfadeStart(s * 200, Duration.zero), isNull);
      expect(crossfadeStart(const Duration(milliseconds: 900), s * 6), isNull);
    });
  });

  group('audio focus policy', () {
    late StreamController<FocusEvent> events;
    late StreamController<void> noisy;
    late _Target target;
    late AudioFocus focus;

    setUp(() {
      events = StreamController<FocusEvent>(sync: true);
      noisy = StreamController<void>(sync: true);
      target = _Target();
      focus = AudioFocus(interruptions: events.stream, becomingNoisy: noisy.stream, activate: () async => true)
        ..target = target;
    });
    tearDown(() async {
      await focus.dispose();
      await events.close();
      await noisy.close();
    });

    test('a phone call pauses and resumes', () {
      events.add(const FocusEvent(begin: true, kind: FocusInterruption.pause));
      expect(target.pauses, 1);
      events.add(const FocusEvent(begin: false, kind: FocusInterruption.pause));
      expect(target.resumes, 1);
    });

    test('no resume if we were not playing', () {
      target.playing = false;
      events.add(const FocusEvent(begin: true, kind: FocusInterruption.pause));
      events.add(const FocusEvent(begin: false, kind: FocusInterruption.pause));
      expect(target.resumes, 0);
    });

    test('unknown interruptions pause without resuming', () {
      events.add(const FocusEvent(begin: true, kind: FocusInterruption.unknown));
      events.add(const FocusEvent(begin: false, kind: FocusInterruption.unknown));
      expect(target.pauses, 1);
      expect(target.resumes, 0);
    });

    test('ducking lowers and restores volume', () {
      events.add(const FocusEvent(begin: true, kind: FocusInterruption.duck));
      expect(target.ducked, isTrue);
      events.add(const FocusEvent(begin: false, kind: FocusInterruption.duck));
      expect(target.ducked, isFalse);
      expect(target.pauses, 0);
    });

    test('unplugging headphones pauses and cancels a pending resume', () {
      events.add(const FocusEvent(begin: true, kind: FocusInterruption.pause));
      target.playing = true; // e.g. user resumed manually during the call
      noisy.add(null);
      expect(target.pauses, 2);
      events.add(const FocusEvent(begin: false, kind: FocusInterruption.pause));
      expect(target.resumes, 0);
    });
  });
}
