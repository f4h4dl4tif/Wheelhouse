import 'dart:math' as math;

/// Converts continuous circular motion into discrete wheel detents, with
/// velocity-based acceleration for long lists. Pure Dart: no widgets.
///
/// Clockwise motion produces positive detents ("down"/"next"), matching the
/// classic players.
class WheelEngine {
  WheelEngine({double sensitivity = 0.5, this.acceleration = true}) {
    this.sensitivity = sensitivity;
  }

  /// Fine-to-coarse: 0 → 12 detents per turn, 1 → 40 detents per turn.
  late int detentsPerRevolution;
  bool acceleration;

  set sensitivity(double s) {
    detentsPerRevolution = (12 + 28 * s.clamp(0.0, 1.0)).round();
  }

  double get radiansPerDetent => 2 * math.pi / detentsPerRevolution;

  double? _lastAngle;
  double _residual = 0;
  double _velocity = 0; // detents per second (EMA, signed)
  Duration? _lastTime;

  /// Total angle turned since [begin], for rotating mechanical-wheel art.
  double rotation = 0;

  void begin(double angle, Duration timestamp) {
    _lastAngle = angle;
    _lastTime = timestamp;
    _residual = 0;
    _velocity = 0;
  }

  void end() {
    _lastAngle = null;
    _lastTime = null;
    _residual = 0;
  }

  bool get active => _lastAngle != null;

  /// Smallest signed difference between two angles, in (-π, π].
  static double angleDelta(double from, double to) {
    var d = to - from;
    while (d > math.pi) {
      d -= 2 * math.pi;
    }
    while (d <= -math.pi) {
      d += 2 * math.pi;
    }
    return d;
  }

  /// Feeds a new finger angle (radians, screen coordinates where +y is down,
  /// so increasing atan2 means clockwise). Returns the movement produced.
  WheelTick update(double angle, Duration timestamp) {
    final last = _lastAngle;
    final lastTime = _lastTime;
    if (last == null || lastTime == null) {
      begin(angle, timestamp);
      return WheelTick.zero;
    }
    final delta = angleDelta(last, angle);
    _lastAngle = angle;
    _lastTime = timestamp;
    rotation += delta;
    return _accumulate(delta / radiansPerDetent, timestamp - lastTime);
  }

  /// Feeds detent-equivalent motion from a mouse wheel or trackpad.
  WheelTick feedDetents(double detents, Duration elapsed) {
    rotation += detents * radiansPerDetent;
    return _accumulate(detents, elapsed);
  }

  WheelTick _accumulate(double detentsFloat, Duration elapsed) {
    final dt = elapsed.inMicroseconds / 1e6;
    if (dt > 0) {
      final instant = detentsFloat / dt;
      // Exponential moving average, ~80 ms time constant.
      final alpha = 1 - math.exp(-dt / 0.08);
      _velocity += (instant - _velocity) * alpha;
    }
    if (dt > 0.35) _velocity = detentsFloat.sign * 0.0; // paused: reset speed

    _residual += detentsFloat;
    // Epsilon guards against float residue (e.g. 11.9999999 after a full turn).
    final detents = (_residual + (_residual.isNegative ? -1e-6 : 1e-6)).truncate();
    _residual -= detents;
    if (detents == 0) return WheelTick(detents: 0, steps: 0, velocity: _velocity);

    final multiplier = acceleration ? accelerationFor(_velocity.abs()) : 1;
    return WheelTick(detents: detents, steps: detents * multiplier, velocity: _velocity);
  }

  /// Slow turning moves one row per detent; fast spins move several, so a
  /// 100k-song list is traversable in a few turns.
  static int accelerationFor(double detentsPerSecond) {
    const threshold = 9.0;
    if (detentsPerSecond <= threshold) return 1;
    final m = 1 + math.pow((detentsPerSecond - threshold) / 7, 1.7);
    return m.clamp(1, 24).floor();
  }
}

class WheelTick {
  const WheelTick({required this.detents, required this.steps, required this.velocity});
  static const zero = WheelTick(detents: 0, steps: 0, velocity: 0);

  /// Physical detents crossed (drives clicks/haptics).
  final int detents;

  /// Rows to move after acceleration.
  final int steps;
  final double velocity;
}

/// Regions of a click wheel.
enum WheelZone { none, center, menu, next, playPause, previous, ring }

/// Geometry helper for hit-testing a wheel centred at the origin.
class WheelGeometry {
  const WheelGeometry({required this.outerRadius, required this.centerRadius});
  final double outerRadius;
  final double centerRadius;

  bool onRing(double dx, double dy) {
    final r = math.sqrt(dx * dx + dy * dy);
    return r > centerRadius && r <= outerRadius;
  }

  /// Zone for a point relative to the wheel centre. The four compass
  /// quadrants map to the classic button layout.
  WheelZone zoneAt(double dx, double dy) {
    final r = math.sqrt(dx * dx + dy * dy);
    if (r <= centerRadius) return WheelZone.center;
    if (r > outerRadius) return WheelZone.none;
    final a = math.atan2(dy, dx); // 0 = right, π/2 = down
    const q = math.pi / 4;
    if (a > -3 * q && a <= -q) return WheelZone.menu;
    if (a > -q && a <= q) return WheelZone.next;
    if (a > q && a <= 3 * q) return WheelZone.playPause;
    return WheelZone.previous;
  }

  static double angleOf(double dx, double dy) => math.atan2(dy, dx);
}

/// Converts scroll-wheel pixels to detents. Trackpads emit many small deltas,
/// mice emit large ones; both feel natural at ~36 px per detent.
class ScrollToDetents {
  ScrollToDetents({this.pixelsPerDetent = 36});
  final double pixelsPerDetent;
  double _residual = 0;

  double feed(double pixels) {
    _residual += pixels / pixelsPerDetent;
    final whole = _residual.truncateToDouble();
    _residual -= whole;
    return whole;
  }
}
