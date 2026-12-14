import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../navigation/wheel_input.dart';
import '../../themes/theme_profile.dart';
import '../../wheel/wheel_engine.dart';
import '../display/glyphs.dart';

/// The interactive wheel. Behaviour depends on [WheelKind]:
/// * click — ring scrolls; tapping a compass point presses that button.
/// * touch / mechanical — ring only scrolls; four separate buttons sit
///   around it (the mechanical wheel visibly rotates under the finger).
/// * touchButtonRow — ring only scrolls; buttons live in [TouchButtonRow].
class ClickWheel extends StatefulWidget {
  const ClickWheel({
    super.key,
    required this.kind,
    required this.finish,
    required this.wheelDiameter,
    required this.centerRatio,
    required this.engine,
    required this.onInput,
    required this.onDetent,
    required this.onPress,
  });

  final WheelKind kind;
  final BodyFinish finish;
  final double wheelDiameter;

  /// Centre button radius / wheel radius.
  final double centerRatio;
  final WheelEngine engine;
  final void Function(WheelInput input) onInput;
  final VoidCallback onDetent;
  final VoidCallback onPress;

  bool get hasOuterButtons => kind == WheelKind.touch || kind == WheelKind.mechanical;

  /// Total widget size including the outer button ring.
  double get size => hasOuterButtons ? wheelDiameter * 1.42 : wheelDiameter * 1.06;

  @override
  State<ClickWheel> createState() => _ClickWheelState();
}

class _ClickWheelState extends State<ClickWheel> {
  int? _pointer;
  WheelZone _downZone = WheelZone.none;
  bool _scrolling = false;
  bool _longFired = false;
  double _turned = 0;
  double? _lastAngle;
  Timer? _holdTimer;
  WheelZone _pressed = WheelZone.none;
  Timer? _pressTimer;

  double get _r => widget.wheelDiameter / 2;

  @override
  void dispose() {
    _holdTimer?.cancel();
    _pressTimer?.cancel();
    super.dispose();
  }

  /// Zone under [local] (relative to the widget's top-left).
  WheelZone _zoneAt(Offset local) {
    final c = Offset(widget.size / 2, widget.size / 2);
    final d = local - c;
    final dist = d.distance;
    final centerR = _r * widget.centerRatio;
    if (dist <= centerR) return WheelZone.center;
    if (dist <= _r) return widget.kind == WheelKind.click ? _compass(d) : WheelZone.ring;
    if (widget.hasOuterButtons && dist <= widget.size / 2) {
      // Outer buttons: only near their compass positions.
      final zone = _compass(d);
      final a = math.atan2(d.dy, d.dx);
      const targets = {
        WheelZone.menu: -math.pi / 2,
        WheelZone.next: 0.0,
        WheelZone.playPause: math.pi / 2,
        WheelZone.previous: math.pi,
      };
      final target = targets[zone]!;
      final diff = WheelEngine.angleDelta(target, a).abs();
      return diff < 0.5 ? zone : WheelZone.none;
    }
    return WheelZone.none;
  }

  WheelZone _compass(Offset d) =>
      WheelGeometry(outerRadius: double.infinity, centerRadius: -1).zoneAt(d.dx, d.dy);

  bool _isRing(Offset local) {
    final d = local - Offset(widget.size / 2, widget.size / 2);
    final dist = d.distance;
    return dist > _r * widget.centerRatio && dist <= _r * 1.04;
  }

  void _down(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _scrolling = false;
    _longFired = false;
    _turned = 0;
    _downZone = _zoneAt(e.localPosition);
    final onRing = _isRing(e.localPosition);
    if (onRing) {
      final d = e.localPosition - Offset(widget.size / 2, widget.size / 2);
      _lastAngle = math.atan2(d.dy, d.dx);
      widget.engine.begin(_lastAngle!, e.timeStamp);
    } else {
      _lastAngle = null;
    }
    if (_downZone != WheelZone.none && _downZone != WheelZone.ring) {
      setState(() => _pressed = _downZone);
      _holdTimer = Timer(const Duration(milliseconds: 600), _onHold);
    }
  }

  void _onHold() {
    if (_scrolling || _pointer == null) return;
    final input = switch (_downZone) {
      WheelZone.center => const SelectHoldInput(),
      WheelZone.menu => const MenuHoldInput(),
      WheelZone.next => const ScanStartInput(forward: true),
      WheelZone.previous => const ScanStartInput(forward: false),
      _ => null,
    };
    if (input == null) return;
    _longFired = true;
    widget.onPress();
    widget.onInput(input);
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer || _lastAngle == null) return;
    final d = e.localPosition - Offset(widget.size / 2, widget.size / 2);
    if (d.distance < _r * widget.centerRatio * 0.6) return; // too close to centre: unstable angle
    final angle = math.atan2(d.dy, d.dx);
    _turned += WheelEngine.angleDelta(_lastAngle!, angle).abs();
    _lastAngle = angle;
    final tick = widget.engine.update(angle, e.timeStamp);
    if (!_scrolling && (_turned > 0.14 || tick.detents != 0)) {
      _scrolling = true;
      _holdTimer?.cancel();
      if (_longFired && (_downZone == WheelZone.next || _downZone == WheelZone.previous)) {
        widget.onInput(const ScanEndInput());
      }
      setState(() => _pressed = WheelZone.none);
    }
    if (tick.detents != 0) {
      for (var i = 0; i < tick.detents.abs(); i++) {
        widget.onDetent();
      }
      widget.onInput(ScrollInput(tick.steps, detents: tick.detents));
    }
    if (widget.kind == WheelKind.mechanical) setState(() {});
  }

  void _up(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _holdTimer?.cancel();
    widget.engine.end();
    final zone = _downZone;
    if (_longFired) {
      if (zone == WheelZone.next || zone == WheelZone.previous) widget.onInput(const ScanEndInput());
    } else if (!_scrolling && e is PointerUpEvent && zone != WheelZone.none && zone != WheelZone.ring) {
      // Fire only if the finger is still on the same control.
      if (_zoneAt(e.localPosition) == zone) _fire(zone);
    }
    _flashRelease();
  }

  void _fire(WheelZone zone) {
    final input = switch (zone) {
      WheelZone.center => const SelectInput(),
      WheelZone.menu => const MenuInput(),
      WheelZone.next => const NextInput(),
      WheelZone.previous => const PreviousInput(),
      WheelZone.playPause => const PlayPauseInput(),
      _ => null,
    };
    if (input == null) return;
    widget.onPress();
    widget.onInput(input);
  }

  void _flashRelease() {
    _pressTimer?.cancel();
    _pressTimer = Timer(const Duration(milliseconds: 90), () {
      if (mounted) setState(() => _pressed = WheelZone.none);
    });
  }

  Widget _semanticButton(String label, WheelZone zone, Offset at, double size) => Positioned(
        left: at.dx - size / 2,
        top: at.dy - size / 2,
        width: size,
        height: size,
        child: Semantics(
          button: true,
          label: label,
          onTap: () => _fire(zone),
          child: const SizedBox.expand(),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final c = s / 2;
    final hit = _r * 0.5;
    final outer = widget.hasOuterButtons ? s / 2 - _r * 0.2 : _r * 0.78;
    return SizedBox.square(
      dimension: s,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: Stack(children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _WheelPainter(
                kind: widget.kind,
                finish: widget.finish,
                wheelRadius: _r,
                centerRatio: widget.centerRatio,
                pressed: _pressed,
                rotation: widget.engine.rotation,
              ),
            ),
          ),
          // Accessible controls (invisible; the painter draws the visuals).
          Semantics(
            label: 'Click wheel. Drag around the ring to scroll.',
            child: const SizedBox.expand(),
          ),
          if (widget.kind != WheelKind.touchButtonRow) ...[
            _semanticButton('Menu', WheelZone.menu, Offset(c, c - outer), hit),
            _semanticButton('Next', WheelZone.next, Offset(c + outer, c), hit),
            _semanticButton('Play or pause', WheelZone.playPause, Offset(c, c + outer), hit),
            _semanticButton('Previous', WheelZone.previous, Offset(c - outer, c), hit),
          ],
          _semanticButton('Select', WheelZone.center, Offset(c, c), _r * widget.centerRatio * 1.6),
        ]),
      ),
    );
  }
}

class _WheelPainter extends CustomPainter {
  _WheelPainter({
    required this.kind,
    required this.finish,
    required this.wheelRadius,
    required this.centerRatio,
    required this.pressed,
    required this.rotation,
  });

  final WheelKind kind;
  final BodyFinish finish;
  final double wheelRadius;
  final double centerRatio;
  final WheelZone pressed;
  final double rotation;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = wheelRadius;
    final cr = r * centerRatio;
    final darkFinish = finish.wheel.computeLuminance() < 0.3;

    if (finish.glass) {
      _glassWheel(canvas, c, r, cr, size);
      return;
    }

    if (kind == WheelKind.touch || kind == WheelKind.mechanical) _outerButtons(canvas, c, r, size);

    // Recessed well around the wheel.
    canvas.drawCircle(
      c,
      r * 1.02,
      Paint()..color = Color.lerp(finish.wheelEdge, const Color(0xFF000000), darkFinish ? 0.35 : 0.12)!,
    );

    // Wheel surface.
    final wheelRect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.25, -0.35),
          radius: 1.1,
          colors: [
            Color.lerp(finish.wheel, const Color(0xFFFFFFFF), darkFinish ? 0.08 : 0.35)!,
            finish.wheel,
            Color.lerp(finish.wheel, const Color(0xFF000000), darkFinish ? 0.25 : 0.08)!,
          ],
          stops: const [0, 0.55, 1],
        ).createShader(wheelRect),
    );

    if (kind == WheelKind.mechanical) _knurl(canvas, c, r, cr);

    // Press feedback on click-wheel quadrants.
    if (kind == WheelKind.click && pressed != WheelZone.none && pressed != WheelZone.center) {
      final start = switch (pressed) {
        WheelZone.menu => -3 * math.pi / 4,
        WheelZone.next => -math.pi / 4,
        WheelZone.playPause => math.pi / 4,
        _ => 3 * math.pi / 4,
      };
      canvas.drawArc(wheelRect, start, math.pi / 2, true, Paint()..color = const Color(0x1A000000));
    }

    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.012
        ..color = finish.wheelEdge,
    );

    if (kind == WheelKind.click) _labels(canvas, c, r);

    // Centre button.
    canvas.drawCircle(c, cr * 1.04, Paint()..color = finish.wheelEdge.withValues(alpha: 0.9));
    final centerRect = Rect.fromCircle(center: c, radius: cr);
    final down = pressed == WheelZone.center;
    canvas.drawCircle(
      c,
      cr,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: down
              ? [Color.lerp(finish.center, const Color(0xFF000000), 0.12)!, finish.center]
              : [
                  Color.lerp(finish.center, const Color(0xFFFFFFFF), darkFinish ? 0.06 : 0.4)!,
                  Color.lerp(finish.center, const Color(0xFF000000), darkFinish ? 0.15 : 0.06)!,
                ],
        ).createShader(centerRect),
    );
    canvas.drawCircle(
      c,
      cr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.01
        ..color = finish.centerEdge,
    );
  }

  /// Liquid Glass controls: a clear glass ring and a glass button lens,
  /// lit along the top edge; pressing makes the glass glow.
  void _glassWheel(Canvas canvas, Offset c, double r, double cr, Size size) {
    if (kind == WheelKind.touch || kind == WheelKind.mechanical) {
      final dist = size.width / 2 - r * 0.2;
      final br = r * 0.17;
      final positions = {
        WheelZone.menu: c + Offset(0, -dist),
        WheelZone.next: c + Offset(dist, 0),
        WheelZone.playPause: c + Offset(0, dist),
        WheelZone.previous: c + Offset(-dist, 0),
      };
      positions.forEach((zone, p) {
        _glassDisc(canvas, p, br, finish.center, pressed == zone);
        final g = br * 0.7;
        final color = finish.wheelLabel;
        switch (zone) {
          case WheelZone.menu:
            _text(canvas, 'MENU', p, br * 0.46, color, weight: FontWeight.w600);
          case WheelZone.next:
            _glyph(canvas, Glyph.next, p, g, color);
          case WheelZone.previous:
            _glyph(canvas, Glyph.previous, p, g, color);
          default:
            _glyph(canvas, Glyph.play, p + Offset(-g * 0.42, 0), g * 0.7, color);
            _glyph(canvas, Glyph.pause, p + Offset(g * 0.42, 0), g * 0.7, color);
        }
      });
    }

    _glassDisc(canvas, c, r, finish.wheel, false);
    if (kind == WheelKind.mechanical) _knurl(canvas, c, r, cr);
    if (kind == WheelKind.click && pressed != WheelZone.none && pressed != WheelZone.center) {
      final start = switch (pressed) {
        WheelZone.menu => -3 * math.pi / 4,
        WheelZone.next => -math.pi / 4,
        WheelZone.playPause => math.pi / 4,
        _ => 3 * math.pi / 4,
      };
      canvas.save();
      canvas.clipPath(Path()
        ..addOval(Rect.fromCircle(center: c, radius: r))
        ..addOval(Rect.fromCircle(center: c, radius: cr * 1.08))
        ..fillType = PathFillType.evenOdd);
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        start,
        math.pi / 2,
        true,
        Paint()
          ..color = Color(finish.dark ? 0x33FFFFFF : 0x4DFFFFFF)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.08),
      );
      canvas.restore();
    }
    if (kind == WheelKind.click) {
      final color = finish.wheelLabel;
      final at = r * 0.79;
      final g = r * 0.11;
      _text(canvas, 'MENU', c + Offset(0, -at), r * 0.1, color, weight: FontWeight.w600);
      _glyph(canvas, Glyph.previous, c + Offset(-at, 0), g, color);
      _glyph(canvas, Glyph.next, c + Offset(at, 0), g, color);
      _glyph(canvas, Glyph.play, c + Offset(-g * 0.55, at), g * 0.8, color);
      _glyph(canvas, Glyph.pause, c + Offset(g * 0.5, at), g * 0.8, color);
    }
    _glassDisc(canvas, c, cr, finish.center, pressed == WheelZone.center, lens: true);
  }

  /// One piece of glass: translucent fill, a lensing highlight, and a rim
  /// that is brightest where light falls (top) and faint at the bottom.
  void _glassDisc(Canvas canvas, Offset c, double r, Color fill, bool down, {bool lens = false}) {
    final rect = Rect.fromCircle(center: c, radius: r);
    // Soft contact shadow so the glass floats just above the body.
    canvas.drawCircle(
      c + Offset(0, r * 0.04),
      r,
      Paint()
        ..color = Color(finish.dark ? 0x40000000 : 0x1F000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.06),
    );
    canvas.drawCircle(c, r, Paint()..color = down ? Color.lerp(fill, const Color(0xFFFFFFFF), 0.25)! : fill);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.85),
          radius: lens ? 0.9 : 0.75,
          colors: [Color(finish.dark ? 0x2EFFFFFF : 0x59FFFFFF), const Color(0x00FFFFFF)],
        ).createShader(rect),
    );
    canvas.drawCircle(
      c,
      r - r * 0.012,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, r * 0.022)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(finish.dark ? 0x80FFFFFF : 0xF2FFFFFF),
            Color(finish.dark ? 0x14FFFFFF : 0x33FFFFFF),
            Color(finish.dark ? 0x33FFFFFF : 0x80FFFFFF),
          ],
          stops: const [0, 0.6, 1],
        ).createShader(rect),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.6, r * 0.008)
        ..color = Color(finish.dark ? 0x40000000 : 0x14000000),
    );
  }

  /// Fine ridges on the rotating mechanical wheel; they turn with the
  /// finger so the motion reads as physical.
  void _knurl(Canvas canvas, Offset c, double r, double cr) {
    final paint = Paint()
      ..color = finish.wheelEdge.withValues(alpha: 0.55)
      ..strokeWidth = r * 0.012
      ..strokeCap = StrokeCap.round;
    const count = 48;
    for (var i = 0; i < count; i++) {
      final a = rotation + i * 2 * math.pi / count;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + dir * (r * 0.86), c + dir * (r * 0.97), paint);
    }
    canvas.drawCircle(
      c,
      (r + cr) / 2 + r * 0.04,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.008
        ..color = finish.wheelEdge.withValues(alpha: 0.4),
    );
  }

  void _labels(Canvas canvas, Offset c, double r) {
    final color = finish.wheelLabel;
    final at = r * 0.79;
    final g = r * 0.115;
    _text(canvas, 'MENU', c + Offset(0, -at), r * 0.105, color);
    _glyph(canvas, Glyph.previous, c + Offset(-at, 0), g, color);
    _glyph(canvas, Glyph.next, c + Offset(at, 0), g, color);
    _glyph(canvas, Glyph.play, c + Offset(-g * 0.55, at), g * 0.8, color);
    _glyph(canvas, Glyph.pause, c + Offset(g * 0.5, at), g * 0.8, color);
  }

  void _outerButtons(Canvas canvas, Offset c, double r, Size size) {
    final dist = size.width / 2 - r * 0.2;
    final br = r * 0.17;
    final positions = {
      WheelZone.menu: c + Offset(0, -dist),
      WheelZone.next: c + Offset(dist, 0),
      WheelZone.playPause: c + Offset(0, dist),
      WheelZone.previous: c + Offset(-dist, 0),
    };
    positions.forEach((zone, p) {
      final down = pressed == zone;
      canvas.drawCircle(p, br * 1.08, Paint()..color = finish.wheelEdge);
      canvas.drawCircle(
        p,
        br,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: down
                ? [Color.lerp(finish.center, const Color(0xFF000000), 0.15)!, finish.center]
                : [Color.lerp(finish.center, const Color(0xFFFFFFFF), 0.4)!, finish.center],
          ).createShader(Rect.fromCircle(center: p, radius: br)),
      );
      final g = br * 0.7;
      switch (zone) {
        case WheelZone.menu:
          _text(canvas, 'MENU', p, br * 0.48, finish.wheelLabel);
        case WheelZone.next:
          _glyph(canvas, Glyph.next, p, g, finish.wheelLabel);
        case WheelZone.previous:
          _glyph(canvas, Glyph.previous, p, g, finish.wheelLabel);
        default:
          _glyph(canvas, Glyph.play, p + Offset(-g * 0.42, 0), g * 0.7, finish.wheelLabel);
          _glyph(canvas, Glyph.pause, p + Offset(g * 0.42, 0), g * 0.7, finish.wheelLabel);
      }
    });
  }

  static void _text(Canvas canvas, String text, Offset center, double size, Color color, {FontWeight? weight}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          // Liquid Glass labels use the system typeface.
          fontFamily: weight == null ? 'WheelHumanist' : 'CupertinoSystemText',
          fontSize: size,
          fontWeight: weight ?? FontWeight.w700,
          fontVariations: [FontVariation('wght', (weight ?? FontWeight.w700).value.toDouble())],
          letterSpacing: size * 0.08,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  static void _glyph(Canvas canvas, Glyph glyph, Offset center, double size, Color color) {
    canvas.save();
    canvas.translate(center.dx - size / 2, center.dy - size / 2);
    GlyphPainterBridge.paint(canvas, glyph, color, Size.square(size));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WheelPainter old) =>
      old.pressed != pressed || old.rotation != rotation || old.finish != finish || old.kind != kind ||
      old.wheelRadius != wheelRadius;
}

/// The touch-button row of the button-row generation: four glowing round
/// buttons above the wheel.
class TouchButtonRow extends StatefulWidget {
  const TouchButtonRow({
    super.key,
    required this.finish,
    required this.width,
    required this.lit,
    required this.onInput,
    required this.onPress,
  });

  final BodyFinish finish;
  final double width;
  final bool lit;
  final void Function(WheelInput input) onInput;
  final VoidCallback onPress;

  @override
  State<TouchButtonRow> createState() => _TouchButtonRowState();
}

class _TouchButtonRowState extends State<TouchButtonRow> {
  int? _down;
  Timer? _hold;
  bool _held = false;

  static const _zones = [WheelZone.previous, WheelZone.menu, WheelZone.playPause, WheelZone.next];

  void _start(int i) {
    setState(() => _down = i);
    _held = false;
    _hold = Timer(const Duration(milliseconds: 600), () {
      _held = true;
      final z = _zones[i];
      final input = switch (z) {
        WheelZone.next => const ScanStartInput(forward: true),
        WheelZone.previous => const ScanStartInput(forward: false),
        WheelZone.menu => const MenuHoldInput(),
        _ => null,
      };
      if (input != null) {
        widget.onPress();
        widget.onInput(input);
      }
    });
  }

  void _end(int i, {required bool cancel}) {
    _hold?.cancel();
    final z = _zones[i];
    if (_held) {
      if (z == WheelZone.next || z == WheelZone.previous) widget.onInput(const ScanEndInput());
    } else if (!cancel) {
      widget.onPress();
      widget.onInput(switch (z) {
        WheelZone.previous => const PreviousInput(),
        WheelZone.menu => const MenuInput(),
        WheelZone.playPause => const PlayPauseInput(),
        _ => const NextInput(),
      });
    }
    setState(() => _down = null);
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.width / 5.2;
    final labels = ['Previous', 'Menu', 'Play or pause', 'Next'];
    return SizedBox(
      width: widget.width,
      height: d * 1.1,
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        for (var i = 0; i < 4; i++)
          Semantics(
            button: true,
            label: labels[i],
            child: GestureDetector(
              onTapDown: (_) => _start(i),
              onTapUp: (_) => _end(i, cancel: false),
              onTapCancel: () => _end(i, cancel: true),
              child: CustomPaint(
                size: Size.square(d),
                painter: _TouchButtonPainter(
                  zone: _zones[i],
                  finish: widget.finish,
                  lit: widget.lit || _down == i,
                  down: _down == i,
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _TouchButtonPainter extends CustomPainter {
  _TouchButtonPainter({required this.zone, required this.finish, required this.lit, required this.down});
  final WheelZone zone;
  final BodyFinish finish;
  final bool lit;
  final bool down;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = finish.wheelEdge);
    canvas.drawCircle(
      c,
      r * 0.94,
      Paint()
        ..shader = RadialGradient(colors: [
          down ? Color.lerp(finish.center, const Color(0xFF000000), 0.1)! : finish.wheel,
          finish.center,
        ]).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    final glow = lit ? finish.buttonGlow : finish.wheelLabel;
    if (lit) {
      canvas.drawCircle(c, r * 0.5, Paint()
        ..color = finish.buttonGlow.withValues(alpha: 0.18)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.3));
    }
    final g = r * 0.62;
    switch (zone) {
      case WheelZone.menu:
        _WheelPainter._text(canvas, 'MENU', c, r * 0.36, glow);
      case WheelZone.previous:
        _WheelPainter._glyph(canvas, Glyph.previous, c, g, glow);
      case WheelZone.next:
        _WheelPainter._glyph(canvas, Glyph.next, c, g, glow);
      default:
        _WheelPainter._glyph(canvas, Glyph.play, c + Offset(-g * 0.4, 0), g * 0.65, glow);
        _WheelPainter._glyph(canvas, Glyph.pause, c + Offset(g * 0.4, 0), g * 0.65, glow);
    }
  }

  @override
  bool shouldRepaint(_TouchButtonPainter old) => old.lit != lit || old.down != down || old.finish != finish;
}

/// Mouse wheel / trackpad support anywhere over the device.
class WheelScrollListener extends StatelessWidget {
  const WheelScrollListener({super.key, required this.converter, required this.engine, required this.onInput,
    required this.onDetent, required this.child});
  final ScrollToDetents converter;
  final WheelEngine engine;
  final void Function(WheelInput) onInput;
  final VoidCallback onDetent;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
        onPointerSignal: (e) {
          if (e is PointerScrollEvent) {
            final detents = converter.feed(e.scrollDelta.dy);
            if (detents == 0) return;
            final tick = engine.feedDetents(detents, const Duration(milliseconds: 16));
            if (tick.detents == 0) return;
            for (var i = 0; i < tick.detents.abs(); i++) {
              onDetent();
            }
            onInput(ScrollInput(tick.steps, detents: tick.detents));
          }
        },
        onPointerPanZoomUpdate: (e) {
          final detents = converter.feed(-e.panDelta.dy);
          if (detents == 0) return;
          final tick = engine.feedDetents(detents, const Duration(milliseconds: 16));
          if (tick.detents == 0) return;
          onDetent();
          onInput(ScrollInput(tick.steps, detents: tick.detents));
        },
        child: child,
      );
}
