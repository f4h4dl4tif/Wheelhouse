import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/wheel/wheel_engine.dart';

void main() {
  Duration ms(int v) => Duration(milliseconds: v);

  test('sensitivity maps to detents per revolution', () {
    expect(WheelEngine(sensitivity: 0).detentsPerRevolution, 12);
    expect(WheelEngine(sensitivity: 1).detentsPerRevolution, 40);
    expect(WheelEngine(sensitivity: 0.5).detentsPerRevolution, 26);
  });

  test('a slow full clockwise turn yields one revolution of detents', () {
    final e = WheelEngine(sensitivity: 0, acceleration: true);
    e.begin(0, Duration.zero);
    var detents = 0, steps = 0;
    // 360° over 4 s in 1° increments: ~3 detents/s, below the acceleration threshold.
    for (var i = 1; i <= 360; i++) {
      final t = e.update(i * math.pi / 180, ms(i * 11));
      detents += t.detents;
      steps += t.steps;
    }
    expect(detents, 12);
    expect(steps, 12);
  });

  test('counter-clockwise produces negative detents and wraps across ±π', () {
    final e = WheelEngine(sensitivity: 0, acceleration: false);
    e.begin(math.pi - 0.1, Duration.zero);
    var total = 0;
    var angle = math.pi - 0.1;
    for (var i = 1; i <= 120; i++) {
      angle -= math.pi / 60; // 3° per step, crossing -π
      if (angle <= -math.pi) angle += 2 * math.pi;
      total += e.update(angle, ms(i * 30)).detents;
    }
    expect(total, -12);
  });

  test('fast spins accelerate; acceleration can be disabled', () {
    int spin(bool accel) {
      final e = WheelEngine(sensitivity: 1, acceleration: accel);
      e.begin(0, Duration.zero);
      var steps = 0;
      for (var i = 1; i <= 360; i++) {
        steps += e.update(i * math.pi / 180 * 4, ms(i)).steps; // 4 turns in 0.36 s
      }
      return steps;
    }

    expect(spin(false), 160);
    expect(spin(true), greaterThan(800));
    expect(spin(true), lessThanOrEqualTo(160 * 24));
  });

  test('jitter below a detent produces nothing', () {
    final e = WheelEngine(sensitivity: 0);
    e.begin(0, Duration.zero);
    var total = 0;
    for (var i = 0; i < 50; i++) {
      total += e.update(i.isEven ? 0.05 : -0.05, ms(i * 16)).detents;
    }
    expect(total, 0);
  });

  test('acceleration curve is monotonic and capped', () {
    var last = 0;
    for (var v = 0.0; v < 400; v += 5) {
      final m = WheelEngine.accelerationFor(v);
      expect(m, greaterThanOrEqualTo(last));
      last = m;
    }
    expect(last, 24);
  });

  test('zones follow the classic compass layout', () {
    const g = WheelGeometry(outerRadius: 100, centerRadius: 30);
    expect(g.zoneAt(0, 0), WheelZone.center);
    expect(g.zoneAt(0, -70), WheelZone.menu);
    expect(g.zoneAt(70, 0), WheelZone.next);
    expect(g.zoneAt(0, 70), WheelZone.playPause);
    expect(g.zoneAt(-70, 0), WheelZone.previous);
    expect(g.zoneAt(0, -120), WheelZone.none);
    expect(g.onRing(50, 50), isTrue);
  });

  test('scroll pixels convert to whole detents with carry-over', () {
    final s = ScrollToDetents(pixelsPerDetent: 36);
    expect(s.feed(20), 0);
    expect(s.feed(20), 1);
    expect(s.feed(-80), -2);
  });
}
