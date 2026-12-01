import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/format.dart';
import '../../data/models/library_models.dart';
import '../../navigation/screens.dart';
import 'display_widgets.dart';
import 'renderer.dart';

/// Perspective album browser. Covers glide toward the selection with an
/// eased, continuous position; side covers turn away in 3D with
/// reflections. Selecting flips the centre cover to its track list.
class CoverFlowView extends StatelessWidget {
  const CoverFlowView({
    super.key,
    required this.screen,
    required this.env,
    this.dark = false,
  });
  final CoverFlowScreen screen;
  final DisplayEnv env;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final size = env.size;
    final body = env.bodyHeight;
    final cover = body * 0.56;
    final ink = dark ? const Color(0xFFF2F4F7) : const Color(0xFFFFFFFF);
    final soft = dark ? const Color(0xFF8A93A3) : const Color(0xFFB9BEC6);
    final count = screen.albums.count;
    if (!screen.albums.ready) return const SizedBox.expand();
    if (count == 0) {
      return ColoredBox(
        color: const Color(0xFF000000),
        child: Center(
          child: Text('No albums', style: env.text(color: ink)),
        ),
      );
    }
    final album = screen.selectedAlbum;
    return ColoredBox(
      color: const Color(0xFF000000),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: screen.selected.toDouble()),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        builder: (context, pos, _) {
          final first = (pos - 5).floor().clamp(0, count - 1);
          final last = (pos + 5).ceil().clamp(0, count - 1);
          final items = <(double, int)>[
            for (var i = first; i <= last; i++) ((i - pos), i),
          ]..sort((a, b) => b.$1.abs().compareTo(a.$1.abs())); // far first
          return Stack(
            children: [
              for (final (offset, i) in items)
                if (!(screen.flipped && i == screen.selected))
                  _cover(context, offset, i, cover, size),
              if (screen.flipped)
                Center(child: _flipped(cover * 1.75, body * 0.86)),
              if (!screen.flipped)
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: body * 0.05,
                  child: Column(
                    children: [
                      Text(
                        album?.title ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: env.text(
                          color: ink,
                          size: env.fontSize * 0.92,
                          weight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        album?.artist ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: env.text(color: soft, size: env.fontSize * 0.8),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _cover(
    BuildContext context,
    double offset,
    int index,
    double cover,
    Size size,
  ) {
    final album = screen.albums.itemAt(index);
    final centre = size.width / 2;
    final abs = offset.abs();
    // Centre cover faces forward; neighbours are pushed aside and turned.
    final x =
        centre +
        (abs < 1
            ? offset * cover * 0.62
            : offset.sign * (cover * 0.62 + (abs - 1) * cover * 0.24));
    final angle = -offset.clamp(-1.0, 1.0) * 1.15;
    final scale = abs < 1 ? 1.0 - abs * 0.12 : 0.88;
    final top = env.bodyHeight * 0.1;
    return Positioned(
      left: x - cover / 2,
      top: top,
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.0022)
          ..rotateY(angle)
          ..scaleByDouble(scale, scale, 1, 1),
        child: Column(
          children: [
            _art(album, cover),
            Reflection(
              size: Size.square(cover),
              fraction: 0.32,
              opacity: 0.4,
              child: _art(album, cover),
            ),
          ],
        ),
      ),
    );
  }

  Widget _art(AlbumEntry? album, double size) =>
      ArtworkView(artworkKey: album?.artworkHash, size: size, decodeWidth: 360);

  Widget _flipped(double width, double height) {
    final tracks = screen.tracks;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.002)
          ..rotateY((1 - t) * math.pi / 2),
        child: child,
      ),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF151922) : const Color(0xFFF4F5F7),
          borderRadius: BorderRadius.circular(env.pixel ? 0 : 6),
          boxShadow: const [
            BoxShadow(color: Color(0x99000000), blurRadius: 12),
          ],
        ),
        padding: const EdgeInsets.all(6),
        child: tracks == null || !tracks.ready
            ? const SizedBox.expand()
            : LayoutBuilder(
                builder: (context, box) {
                  final rowH = env.fontSize * 1.35;
                  final rows = (box.maxHeight / rowH).floor();
                  final top = (screen.trackSelected - rows + 1).clamp(
                    0,
                    (tracks.count - rows).clamp(0, 1 << 20),
                  );
                  return Column(
                    children: [
                      for (
                        var i = top;
                        i < (top + rows).clamp(0, tracks.count);
                        i++
                      )
                        Builder(
                          builder: (context) {
                            final t = tracks.itemAt(i);
                            final selected = i == screen.trackSelected;
                            final fg = selected
                                ? const Color(0xFFFFFFFF)
                                : (dark
                                      ? const Color(0xFFE6E9EE)
                                      : const Color(0xFF111111));
                            return Container(
                              height: rowH,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              decoration: selected
                                  ? BoxDecoration(
                                      color: env.c.accent,
                                      borderRadius: BorderRadius.circular(4),
                                    )
                                  : null,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      t?.title ?? '',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: env.text(
                                        size: env.fontSize * 0.78,
                                        color: fg,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    t == null ? '' : formatClock(t.duration),
                                    style: env.text(
                                      size: env.fontSize * 0.7,
                                      color: fg.withValues(alpha: 0.7),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
