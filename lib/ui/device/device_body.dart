import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../themes/theme_profile.dart';

/// Paints the front plate of the device: gradient body, glossy acrylic or
/// brushed-aluminium finish, edge highlights and the screen bezel. All
/// procedural; no bitmap assets.
class DeviceBodyPainter extends CustomPainter {
  DeviceBodyPainter({
    required this.finish,
    required this.geometry,
    required this.screenRect,
    required this.fullBleed,
    this.nativeGlass = false,
  });

  final BodyFinish finish;

  /// The window supplies real Liquid Glass beneath the body (macOS 26+), so
  /// only the edge light and specular highlights are painted here.
  final bool nativeGlass;
  final DeviceGeometry geometry;

  /// Screen rectangle in body coordinates.
  final Rect screenRect;

  /// On phones the body fills the whole display, so no outer edge is drawn.
  final bool fullBleed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = fullBleed ? 0.0 : size.width * geometry.cornerRadius;
    final body = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    if (finish.glass) {
      _glass(canvas, size, body);
      return;
    }

    canvas.save();
    canvas.clipRRect(body);
    // On a phone the shell paints the body colour across the whole screen;
    // painting it again here (with its sheen) left a visible seam.
    if (!fullBleed) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: finish.body,
          ).createShader(rect),
      );
    }

    if (finish.brushed) _brushed(canvas, size);

    if (finish.gloss > 0 && !fullBleed) {
      // A soft diagonal sheen across the upper body, like polished acrylic.
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: const Alignment(0.6, 0.2),
            colors: [
              const Color(0xFFFFFFFF).withValues(alpha: 0.32 * finish.gloss),
              const Color(0xFFFFFFFF).withValues(alpha: 0.0),
            ],
          ).createShader(rect),
      );
    }
    canvas.restore();

    if (!fullBleed) {
      // Rim light and a thin dark outline.
      canvas.drawRRect(
        body.deflate(size.width * 0.004),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.008
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [const Color(0x66FFFFFF), const Color(0x00FFFFFF), const Color(0x22000000)],
          ).createShader(rect),
      );
      canvas.drawRRect(
        body,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.003
          ..color = const Color(0x55000000),
      );
    }

    // Screen bezel.
    final pad = size.width * geometry.bezelPadding;
    final bezel = RRect.fromRectAndRadius(screenRect.inflate(pad), Radius.circular(pad * 0.9));
    canvas.drawRRect(bezel, Paint()..color = finish.bezel);
    canvas.drawRRect(
      bezel,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.004
        ..color = const Color(0x33FFFFFF),
    );
  }

  /// Liquid Glass slab: a thin bright rim that catches light at the top
  /// left, a soft inner glow, and the display set into it as a dark panel
  /// with continuous corners.
  void _glass(Canvas canvas, Size size, RRect body) {
    final rect = Offset.zero & size;
    final w = size.width;
    // On a phone the whole screen is the glass surface (drawn by the shell
    // edge to edge): no slab, rim or outline, only the display panel.
    if (fullBleed) {
      _glassPanel(canvas, w);
      return;
    }
    if (!nativeGlass) {
      // No system glass behind the window: a frosted fill keeps the body
      // readable over any desktop.
      canvas.drawRRect(
        body,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: finish.dark
                ? const [Color(0xB32C2C2E), Color(0xA61C1C1E)]
                : const [Color(0xC7FAFAFC), Color(0xB8EDEDF2)],
          ).createShader(rect),
      );
    }
    // Very light tint so the slab reads as one object.
    canvas.drawRRect(
      body,
      Paint()
        ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: finish.body)
            .createShader(rect),
    );
    // Specular sheen across the top-left.
    canvas.save();
    canvas.clipRRect(body);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: const Alignment(0.1, -0.2),
          colors: [Color(finish.dark ? 0x1FFFFFFF : 0x40FFFFFF), const Color(0x00FFFFFF)],
        ).createShader(rect),
    );
    canvas.restore();
    // Edge light: bright where light hits (top, left), fading round the rest.
    canvas.drawRRect(
      body.deflate(w * 0.003),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.006
        ..shader = SweepGradient(
          center: Alignment.center,
          colors: [
            Color(finish.dark ? 0x26FFFFFF : 0x40FFFFFF), // right
            Color(finish.dark ? 0x0DFFFFFF : 0x1AFFFFFF), // bottom
            Color(finish.dark ? 0x40FFFFFF : 0x8CFFFFFF), // left
            Color(finish.dark ? 0x73FFFFFF : 0xE6FFFFFF), // top
            Color(finish.dark ? 0x26FFFFFF : 0x40FFFFFF),
          ],
          stops: const [0, 0.25, 0.5, 0.75, 1],
        ).createShader(rect),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.0025
        ..color = Color(finish.dark ? 0x33000000 : 0x1F000000),
    );

    _glassPanel(canvas, w);
  }

  /// Display panel, inset like a modern device's edge-to-edge glass.
  void _glassPanel(Canvas canvas, double w) {
    final pad = w * geometry.bezelPadding * 0.75;
    final panel = RRect.fromRectAndRadius(screenRect.inflate(pad), Radius.circular(w * 0.06));
    canvas.drawRRect(
      panel.shift(Offset(0, w * 0.006)),
      Paint()
        ..color = const Color(0x40000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.02),
    );
    canvas.drawRRect(panel, Paint()..color = const Color(0xFF000000));
    canvas.drawRRect(
      panel,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.004
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x66FFFFFF), Color(0x14FFFFFF)],
        ).createShader(panel.outerRect),
    );
  }

  /// Deterministic fine horizontal grain for anodised aluminium.
  void _brushed(Canvas canvas, Size size) {
    final rng = math.Random(7);
    final paint = Paint()..strokeWidth = math.max(0.5, size.height / 900);
    for (var y = 0.0; y < size.height; y += size.height / 420) {
      final light = rng.nextBool();
      paint.color = (light ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
          .withValues(alpha: 0.025 + rng.nextDouble() * 0.03);
      canvas.drawLine(Offset(0, y), Offset(size.width, y + rng.nextDouble() * 0.6), paint);
    }
  }

  @override
  bool shouldRepaint(DeviceBodyPainter old) =>
      old.finish != finish ||
      old.screenRect != screenRect ||
      old.fullBleed != fullBleed ||
      old.geometry != geometry ||
      old.nativeGlass != nativeGlass;
}

/// Subtle glass reflection and LCD pixel grid drawn over the display.
class GlassOverlayPainter extends CustomPainter {
  GlassOverlayPainter({required this.pixelGrid, required this.nativeSize, required this.ink});
  final bool pixelGrid;
  final Size nativeSize;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    if (pixelGrid) {
      final sx = size.width / nativeSize.width;
      final sy = size.height / nativeSize.height;
      if (sx >= 2.2) {
        final grid = Paint()
          ..color = ink.withValues(alpha: 0.07)
          ..strokeWidth = math.max(0.6, sx * 0.12);
        for (var x = 0.0; x <= nativeSize.width; x++) {
          canvas.drawLine(Offset(x * sx, 0), Offset(x * sx, size.height), grid);
        }
        for (var y = 0.0; y <= nativeSize.height; y++) {
          canvas.drawLine(Offset(0, y * sy), Offset(size.width, y * sy), grid);
        }
      }
    }
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment(0.2, 0.4),
          colors: [Color(0x1AFFFFFF), Color(0x00FFFFFF)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(GlassOverlayPainter old) => old.pixelGrid != pixelGrid || old.nativeSize != nativeSize;
}
