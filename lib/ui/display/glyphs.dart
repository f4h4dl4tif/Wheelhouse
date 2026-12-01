import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Original icon set. Each glyph exists as a 7×7 bitmap (drawn pixel-exact
/// on the reflective-LCD eras) and as a smooth vector (colour eras).
enum Glyph { play, pause, next, previous, chevron, speaker, shuffle, repeat, repeatOne, check, star, dot, heart, menuBars }

const Map<Glyph, List<String>> _bitmaps = {
  Glyph.play: ['#......', '###....', '#####..', '#######', '#####..', '###....', '#......'],
  Glyph.pause: ['##.##..', '##.##..', '##.##..', '##.##..', '##.##..', '##.##..', '##.##..'],
  Glyph.next: ['#..#..#', '##.##.#', '#####.#', '#######', '#####.#', '##.##.#', '#..#..#'],
  Glyph.previous: ['#..#..#', '#.##.##', '#.#####', '#######', '#.#####', '#.##.##', '#..#..#'],
  Glyph.chevron: ['.#.....', '..#....', '...#...', '....#..', '...#...', '..#....', '.#.....'],
  Glyph.speaker: ['...#...', '..##.#.', '####..#', '####..#', '####..#', '..##.#.', '...#...'],
  Glyph.shuffle: ['....##.', '##.#..#', '..#..#.', '..#....', '..#..#.', '##.#..#', '....##.'],
  Glyph.repeat: ['.####..', '#....#.', '#...###', '#....#.', '.#....#', '###...#', '.#....#'],
  Glyph.repeatOne: ['.####..', '#....#.', '#..#.#.', '#.##...', '...#..#', '...#..#', '..###..'],
  Glyph.check: ['.......', '......#', '.....##', '#...##.', '##.##..', '.###...', '..#....'],
  Glyph.star: ['...#...', '...#...', '#######', '.#####.', '..###..', '.##.##.', '##...##'],
  Glyph.dot: ['.......', '.......', '..###..', '..###..', '..###..', '.......', '.......'],
  Glyph.heart: ['.##.##.', '#######', '#######', '.#####.', '..###..', '...#...', '.......'],
  Glyph.menuBars: ['.......', '#######', '.......', '#######', '.......', '#######', '.......'],
};

class GlyphView extends StatelessWidget {
  const GlyphView(this.glyph, {super.key, required this.size, required this.color, this.pixel = false});
  final Glyph glyph;
  final double size;
  final Color color;
  final bool pixel;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _GlyphPainter(glyph, color, pixel)),
      );
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color, this.pixel);
  final Glyph glyph;
  final Color color;
  final bool pixel;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = !pixel;
    if (pixel) {
      final rows = _bitmaps[glyph]!;
      final cell = size.width / 7;
      for (var y = 0; y < rows.length; y++) {
        for (var x = 0; x < rows[y].length; x++) {
          if (rows[y][x] == '#') {
            canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + 0.02, cell + 0.02), paint);
          }
        }
      }
      return;
    }
    final w = size.width;
    final h = size.height;
    final path = Path();
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.13
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (glyph) {
      case Glyph.play:
        path
          ..moveTo(w * 0.15, h * 0.08)
          ..lineTo(w * 0.92, h * 0.5)
          ..lineTo(w * 0.15, h * 0.92)
          ..close();
        canvas.drawPath(path, paint);
      case Glyph.pause:
        canvas.drawRRect(RRect.fromLTRBR(w * 0.12, h * 0.08, w * 0.4, h * 0.92, Radius.circular(w * 0.06)), paint);
        canvas.drawRRect(RRect.fromLTRBR(w * 0.6, h * 0.08, w * 0.88, h * 0.92, Radius.circular(w * 0.06)), paint);
      case Glyph.next || Glyph.previous:
        canvas.save();
        if (glyph == Glyph.previous) {
          canvas.translate(w, 0);
          canvas.scale(-1, 1);
        }
        for (final x0 in [0.02, 0.4]) {
          canvas.drawPath(
            Path()
              ..moveTo(w * x0, h * 0.15)
              ..lineTo(w * (x0 + 0.42), h * 0.5)
              ..lineTo(w * x0, h * 0.85)
              ..close(),
            paint,
          );
        }
        canvas.drawRect(Rect.fromLTRB(w * 0.84, h * 0.15, w * 0.97, h * 0.85), paint);
        canvas.restore();
      case Glyph.chevron:
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.3, h * 0.12)
            ..lineTo(w * 0.72, h * 0.5)
            ..lineTo(w * 0.3, h * 0.88),
          stroke..strokeWidth = w * 0.16,
        );
      case Glyph.speaker:
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.05, h * 0.35)
            ..lineTo(w * 0.25, h * 0.35)
            ..lineTo(w * 0.5, h * 0.1)
            ..lineTo(w * 0.5, h * 0.9)
            ..lineTo(w * 0.25, h * 0.65)
            ..lineTo(w * 0.05, h * 0.65)
            ..close(),
          paint,
        );
        canvas.drawArc(Rect.fromCircle(center: Offset(w * 0.5, h * 0.5), radius: w * 0.25), -0.9, 1.8, false,
            stroke..strokeWidth = w * 0.1);
        canvas.drawArc(Rect.fromCircle(center: Offset(w * 0.5, h * 0.5), radius: w * 0.42), -0.9, 1.8, false, stroke);
      case Glyph.shuffle:
        stroke.strokeWidth = w * 0.11;
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.05, h * 0.25)
            ..cubicTo(w * 0.45, h * 0.25, w * 0.45, h * 0.75, w * 0.85, h * 0.75),
          stroke,
        );
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.05, h * 0.75)
            ..cubicTo(w * 0.45, h * 0.75, w * 0.45, h * 0.25, w * 0.85, h * 0.25),
          stroke,
        );
        for (final y in [0.25, 0.75]) {
          canvas.drawPath(
            Path()
              ..moveTo(w * 0.78, h * (y - 0.14))
              ..lineTo(w * 0.98, h * y)
              ..lineTo(w * 0.78, h * (y + 0.14))
              ..close(),
            paint,
          );
        }
      case Glyph.repeat || Glyph.repeatOne:
        stroke.strokeWidth = w * 0.11;
        canvas.drawRRect(RRect.fromLTRBR(w * 0.08, h * 0.22, w * 0.92, h * 0.78, Radius.circular(w * 0.2)), stroke);
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.55, h * 0.06)
            ..lineTo(w * 0.75, h * 0.22)
            ..lineTo(w * 0.55, h * 0.38)
            ..close(),
          paint,
        );
        if (glyph == Glyph.repeatOne) {
          canvas.drawCircle(Offset(w * 0.5, h * 0.5), w * 0.17, paint);
          final tp = TextPainter(
            text: TextSpan(text: '1', style: TextStyle(color: const Color(0xFFFFFFFF), fontSize: w * 0.26, fontWeight: FontWeight.w800)),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(canvas, Offset(w * 0.5 - tp.width / 2, h * 0.5 - tp.height / 2));
        }
      case Glyph.check:
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.1, h * 0.55)
            ..lineTo(w * 0.4, h * 0.82)
            ..lineTo(w * 0.92, h * 0.2),
          stroke..strokeWidth = w * 0.15,
        );
      case Glyph.star:
        final c = Offset(w / 2, h / 2 + h * 0.04);
        final outer = w * 0.5;
        final inner = w * 0.22;
        for (var i = 0; i < 10; i++) {
          final r = i.isEven ? outer : inner;
          final a = -1.5708 + i * 0.6283;
          final pt = c + Offset(r * math.cos(a), r * math.sin(a));
          i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
        }
        canvas.drawPath(path..close(), paint);
      case Glyph.dot:
        canvas.drawCircle(Offset(w / 2, h / 2), w * 0.18, paint);
      case Glyph.heart:
        path
          ..moveTo(w * 0.5, h * 0.88)
          ..cubicTo(w * 0.05, h * 0.55, w * 0.0, h * 0.18, w * 0.28, h * 0.12)
          ..cubicTo(w * 0.42, h * 0.1, w * 0.5, h * 0.22, w * 0.5, h * 0.3)
          ..cubicTo(w * 0.5, h * 0.22, w * 0.58, h * 0.1, w * 0.72, h * 0.12)
          ..cubicTo(w * 1.0, h * 0.18, w * 0.95, h * 0.55, w * 0.5, h * 0.88)
          ..close();
        canvas.drawPath(path, paint);
      case Glyph.menuBars:
        for (final y in [0.25, 0.5, 0.75]) {
          canvas.drawLine(Offset(w * 0.1, h * y), Offset(w * 0.9, h * y), stroke..strokeWidth = w * 0.12);
        }
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color || old.pixel != pixel;
}

/// Paints a glyph directly onto a canvas (used by other painters).
class GlyphPainterBridge {
  static void paint(Canvas canvas, Glyph glyph, Color color, Size size, {bool pixel = false}) =>
      _GlyphPainter(glyph, color, pixel).paint(canvas, size);
}
