import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../app/services.dart';

/// Album artwork from the artwork repository with an original placeholder.
class ArtworkView extends StatefulWidget {
  const ArtworkView({
    super.key,
    required this.artworkKey,
    required this.size,
    this.radius = 0,
    this.placeholderColors = const [Color(0xFF8E9AAF), Color(0xFF5B6478)],
    this.decodeWidth = 300,
    this.fit = BoxFit.cover,
  });

  final String? artworkKey;
  final double size;
  final double radius;
  final List<Color> placeholderColors;

  /// Decode resolution (physical pixels). Keeps memory bounded on huge art.
  final int decodeWidth;
  final BoxFit fit;

  @override
  State<ArtworkView> createState() => _ArtworkViewState();
}

class _ArtworkViewState extends State<ArtworkView> {
  String? _path;
  String? _resolvedFor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(ArtworkView old) {
    super.didUpdateWidget(old);
    if (old.artworkKey != widget.artworkKey) _resolve();
  }

  void _resolve() {
    final key = widget.artworkKey;
    if (key == _resolvedFor) return;
    _resolvedFor = key;
    if (key == null) {
      setState(() => _path = null);
      return;
    }
    Services.of(context).artwork.resolvePath(key).then((p) {
      if (mounted && _resolvedFor == key) setState(() => _path = p);
    });
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    final Widget child = path == null
        ? _Placeholder(size: widget.size, colors: widget.placeholderColors)
        : Image.file(
            File(path),
            width: widget.size,
            height: widget.size,
            fit: widget.fit,
            cacheWidth: widget.decodeWidth,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _Placeholder(size: widget.size, colors: widget.placeholderColors),
          );
    return SizedBox.square(
      dimension: widget.size,
      child: widget.radius > 0 ? ClipRRect(borderRadius: BorderRadius.circular(widget.radius), child: child) : child,
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.size, required this.colors});
  final double size;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
        ),
        child: CustomPaint(size: Size.square(size), painter: _NotePainter()),
      );
}

/// An original two-note emblem used where artwork is missing.
class _NotePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final paint = Paint()..color = const Color(0x8CFFFFFF);
    canvas.drawCircle(Offset(w * 0.36, w * 0.68), w * 0.09, paint);
    canvas.drawCircle(Offset(w * 0.66, w * 0.6), w * 0.09, paint);
    final stem = Paint()
      ..color = const Color(0x8CFFFFFF)
      ..strokeWidth = w * 0.045;
    canvas.drawLine(Offset(w * 0.43, w * 0.68), Offset(w * 0.43, w * 0.3), stem);
    canvas.drawLine(Offset(w * 0.73, w * 0.6), Offset(w * 0.73, w * 0.22), stem);
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.41, w * 0.28)
        ..lineTo(w * 0.75, w * 0.2)
        ..lineTo(w * 0.75, w * 0.3)
        ..lineTo(w * 0.41, w * 0.38)
        ..close(),
      paint,
    );
  }

  @override
  bool shouldRepaint(_NotePainter oldDelegate) => false;
}

/// Scrolls text that does not fit, pausing at each end (Now Playing lines).
class Marquee extends StatefulWidget {
  const Marquee(this.text, {super.key, required this.style, this.align = TextAlign.left, this.velocity = 18});
  final String text;
  final TextStyle style;
  final TextAlign align;

  /// Logical pixels per second.
  final double velocity;

  @override
  State<Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<Marquee> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  double _overflow = 0;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _configure(double overflow) {
    if ((overflow - _overflow).abs() < 0.5) return;
    _overflow = overflow;
    if (overflow <= 0) {
      _c.stop();
      _c.value = 0;
      return;
    }
    final travel = overflow / widget.velocity;
    _c.duration = Duration(milliseconds: ((travel + 3.0) * 1000).round());
    _c.repeat();
  }

  @override
  void didUpdateWidget(Marquee old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _overflow = -1;
      _c.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final tp = TextPainter(
        text: TextSpan(text: widget.text, style: widget.style),
        maxLines: 1,
        textDirection: Directionality.of(context),
      )..layout();
      final overflow = tp.width - constraints.maxWidth;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _configure(overflow);
      });
      if (overflow <= 0) {
        return Text(widget.text, style: widget.style, maxLines: 1, textAlign: widget.align, softWrap: false);
      }
      return ClipRect(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            // 1.5 s pause, travel, 1.5 s pause.
            final total = _c.duration?.inMilliseconds ?? 1;
            final pause = 1500 / total;
            final t = _c.value;
            final f = t < pause ? 0.0 : (t > 1 - pause ? 1.0 : (t - pause) / (1 - 2 * pause));
            return Transform.translate(offset: Offset(-overflow * f, 0), child: child);
          },
          child: Text(widget.text, style: widget.style, maxLines: 1, softWrap: false, overflow: TextOverflow.visible),
        ),
      );
    });
  }
}

/// Slow pan-and-zoom slideshow of album art for split-screen menus.
class KenBurnsSlideshow extends StatefulWidget {
  const KenBurnsSlideshow({super.key, required this.keys, required this.size, this.crossfadeOnly = false});
  final List<String> keys;
  final Size size;

  /// Simpler crossfade without motion (used by one generation).
  final bool crossfadeOnly;

  @override
  State<KenBurnsSlideshow> createState() => _KenBurnsSlideshowState();
}

class _KenBurnsSlideshowState extends State<KenBurnsSlideshow> with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(vsync: this, duration: const Duration(seconds: 8))
    ..repeat();
  int _index = 0;
  Timer? _timer;
  final _rng = math.Random();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (widget.keys.length > 1) setState(() => _index = (_index + 1) % widget.keys.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.keys.isEmpty) {
      return ArtworkView(artworkKey: null, size: widget.size.height);
    }
    final key = widget.keys[_index % widget.keys.length];
    final side = math.max(widget.size.width, widget.size.height) * 1.2;
    final dir = (_index.isEven ? 1 : -1) * (0.5 + _rng.nextDouble() * 0.0);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 900),
        child: AnimatedBuilder(
          key: ValueKey(key),
          animation: _motion,
          builder: (context, child) {
            if (widget.crossfadeOnly) return child!;
            final t = _motion.value;
            return Transform.translate(
              offset: Offset(dir * (t - 0.5) * side * 0.12, (0.5 - t) * side * 0.06),
              child: Transform.scale(scale: 1.0 + t * 0.12, child: child),
            );
          },
          child: OverflowBox(
            maxWidth: side,
            maxHeight: side,
            child: ArtworkView(artworkKey: key, size: side, decodeWidth: 480),
          ),
        ),
      ),
    );
  }
}

/// A mirrored, fading reflection of [child] (which is [size] large), showing
/// the top [fraction] of the mirror image.
class Reflection extends StatelessWidget {
  const Reflection({super.key, required this.child, required this.size, this.fraction = 0.3, this.opacity = 0.35});
  final Widget child;
  final Size size;
  final double fraction;
  final double opacity;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size.width,
        height: size.height * fraction,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: size.height,
            maxHeight: size.height,
            minWidth: size.width,
            maxWidth: size.width,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, fraction],
                colors: [Color.fromRGBO(255, 255, 255, opacity), const Color(0x00FFFFFF)],
              ).createShader(r),
              child: Transform.flip(flipY: true, child: child),
            ),
          ),
        ),
      );
}
