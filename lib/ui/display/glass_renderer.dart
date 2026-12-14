import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import '../../playback/playback_state.dart';
import 'cover_flow_view.dart';
import 'display_widgets.dart';
import 'glyphs.dart';
import 'renderer.dart';

/// Liquid Glass display, after Apple's current design language: system
/// typeface and colours that follow light/dark appearance, content first
/// with controls floating above it in glass, a tinted glass capsule for the
/// selection, inset hairline separators, and a Now Playing screen washed in
/// the artwork's colours.
class GlassRenderer extends DisplayRenderer {
  const GlassRenderer(super.env);

  bool get _dark => c.background.computeLuminance() < 0.2;

  // ------------------------------------------------------------ materials

  /// A piece of Liquid Glass: blurs and brightens what is behind it, with a
  /// specular rim brighter at the top edge.
  Widget glass({
    required Widget child,
    required BorderRadius radius,
    Color? tint,
    EdgeInsets padding = EdgeInsets.zero,
    bool shadow = true,
  }) {
    final fill = tint ?? (_dark ? const Color(0x2EFFFFFF) : const Color(0x99FFFFFF));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: shadow
            ? [BoxShadow(color: Color(_dark ? 0x59000000 : 0x1F000000), blurRadius: 10, offset: const Offset(0, 3))]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color.lerp(fill, const Color(0xFFFFFFFF), tint == null ? 0.12 : 0.18)!, fill],
              ),
            ),
            child: CustomPaint(
              foregroundPainter: _RimPainter(radius: radius, dark: _dark || tint != null),
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Decoration background() => BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [c.background, c.backgroundBottom],
    ),
  );

  // ------------------------------------------------------------ chrome

  @override
  Widget titleBar(String title, PlaybackState playback) => SizedBox(
    height: p.titleBarHeight,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 5, 8, 3),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Align(
              alignment: Alignment.centerLeft,
              child: playback.hasTrack
                  ? glass(
                      radius: BorderRadius.circular(13),
                      padding: const EdgeInsets.all(7.5),
                      child: GlyphView(playback.playing ? Glyph.play : Glyph.pause, size: 11, color: c.ink),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: env.text(size: 15, weight: FontWeight.w600, color: c.titleInk).copyWith(letterSpacing: -0.2),
            ),
          ),
          SizedBox(
            width: 56,
            child: Align(
              alignment: Alignment.centerRight,
              child: playback.shuffle || playback.repeat.name != 'off'
                  ? glass(
                      radius: BorderRadius.circular(13),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7.5),
                      child: statusIcons(playback, c.ink, 11),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    ),
  );

  // ------------------------------------------------------------ lists

  /// Selection: a capsule of glass tinted with the accent colour.
  @override
  Decoration highlightDecoration({bool rounded = true}) => BoxDecoration(
    borderRadius: BorderRadius.circular(env.rowHeight / 2),
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color.lerp(c.accent, const Color(0xFFFFFFFF), 0.14)!, c.accent],
    ),
    border: Border.all(color: const Color(0x59FFFFFF), width: 0.6),
    boxShadow: [BoxShadow(color: c.accent.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 2))],
  );

  @override
  Widget row(ListScreen s, int index, MenuRow? row, bool selected) {
    if (row == null) return const SizedBox.expand();
    final fg = selected ? const Color(0xFFFFFFFF) : (row.enabled ? c.ink : c.inkSoft);
    final secondary = selected ? const Color(0xCCFFFFFF) : c.inkSoft;
    final twoLine = s.twoLine && row.detail != null;
    final hasArt = s.twoLine && row.artworkKey != null;
    final last = index == s.source.count - 1;
    final nextSelected = index + 1 == s.selected;
    final content = Row(
      children: [
        if (hasArt) ...[
          ArtworkView(artworkKey: row.artworkKey, size: env.rowHeight - 6, radius: 4, decodeWidth: 96),
          const SizedBox(width: 9),
        ],
        Expanded(
          child: twoLine
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: env.text(size: env.fontSize * 0.9, color: fg, height: 1.1).copyWith(letterSpacing: -0.2),
                    ),
                    Text(
                      row.detail!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: env.text(size: env.fontSize * 0.74, color: secondary, height: 1.15),
                    ),
                  ],
                )
              : Text(
                  row.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: env.text(color: fg).copyWith(letterSpacing: -0.2),
                ),
        ),
        const SizedBox(width: 6),
        trailing(row, selected, selected ? fg : c.inkSoft, isPlaying: isNowPlayingRow(row)),
      ],
    );
    return Stack(
      children: [
        // Inset hairline separator, hidden next to the selection capsule.
        if (!selected && !nextSelected && !last)
          Positioned(
            left: hasArt ? 14 + env.rowHeight + 3 : 14,
            right: 6,
            bottom: 0,
            height: 0.5,
            child: ColoredBox(color: c.divider),
          ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: selected ? highlightDecoration() : const BoxDecoration(),
          child: content,
        ),
      ],
    );
  }

  @override
  double get scrollbarWidth => 5;

  @override
  Widget scrollbar(int top, int visible, int total) => LayoutBuilder(
    builder: (context, box) {
      final h = box.maxHeight - 8;
      final thumb = (h * visible / total).clamp(16.0, h);
      final offset = total <= visible ? 0.0 : (h - thumb) * top / (total - visible);
      return Stack(
        children: [
          Positioned(
            top: 4 + offset,
            right: 1.5,
            width: 2.5,
            height: thumb,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.inkSoft.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
      );
    },
  );

  @override
  Widget letterOverlay(String letter) => glass(
    radius: BorderRadius.circular(16),
    child: SizedBox(
      width: 64,
      height: 64,
      child: Center(
        child: Text(letter, style: env.text(size: 34, weight: FontWeight.w600)),
      ),
    ),
  );

  // ------------------------------------------------------------ playback

  @override
  Widget progressBar(double fraction, {required bool scrub, Color? fill, Color? track}) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      final h = scrub ? 7.0 : 4.0;
      return SizedBox(
        height: 12,
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: h,
              decoration: BoxDecoration(color: track ?? c.progressTrack, borderRadius: BorderRadius.circular(h)),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: h,
              width: (w * fraction).clamp(h, w),
              decoration: BoxDecoration(color: fill ?? c.progressFill, borderRadius: BorderRadius.circular(h)),
            ),
          ],
        ),
      );
    },
  );

  @override
  Widget nowPlaying(NowPlayingScreen s) {
    final pb = env.services.playback;
    // Like the Music app, the player is always light text over the
    // artwork's own colours.
    const ink = Color(0xFFFFFFFF);
    const soft = Color(0x99FFFFFF);
    return ValueListenableBuilder<PlaybackState>(
      valueListenable: pb.state,
      builder: (context, st, _) {
        final t = st.track;
        if (t == null) return emptyState('Nothing Playing');
        final art = env.bodyHeight * 0.6;
        TextStyle text(double size, {FontWeight weight = FontWeight.w400, Color color = ink}) =>
            env.text(size: size, weight: weight, color: color).copyWith(letterSpacing: -0.2);
        return Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: const Color(0xFF1C1C1E))),
            Positioned.fill(
              child: ClipRect(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30, tileMode: TileMode.mirror),
                  child: OverflowBox(
                    maxWidth: env.size.width * 1.5,
                    maxHeight: env.size.width * 1.5,
                    child: ArtworkView(artworkKey: t.artworkHash, size: env.size.width * 1.5, decodeWidth: 160),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    // Keeps white text readable over light artwork.
                    colors: [const Color(0x73000000), const Color(0xA6000000)],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 10),
              child: Column(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            boxShadow: const [
                              BoxShadow(color: Color(0x66000000), blurRadius: 18, offset: Offset(0, 8)),
                            ],
                          ),
                          child: ArtworkView(artworkKey: t.artworkHash, size: art, radius: 8, decodeWidth: 480),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Marquee(t.title, style: text(env.fontSize * 1.05, weight: FontWeight.w600)),
                              const SizedBox(height: 2),
                              Marquee(t.artist, style: text(env.fontSize * 0.95, color: soft)),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Text(
                                    '${st.queueIndex + 1} of ${st.queueLength}',
                                    style: text(env.fontSize * 0.72, color: soft),
                                  ),
                                  if (t.isFavorite) ...[
                                    const SizedBox(width: 7),
                                    GlyphView(Glyph.heart, size: 10, color: c.accent),
                                  ],
                                ],
                              ),
                              if (s.mode == NowPlayingMode.rating || t.rating > 0) ...[
                                const SizedBox(height: 6),
                                stars(t.rating, ink, 9),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  ValueListenableBuilder<PositionState>(
                    valueListenable: pb.position,
                    builder: (context, pos, _) {
                      Widget panel;
                      if (s.volumeVisible) {
                        panel = SizedBox(
                          height: 26,
                          child: Row(
                            children: [
                              GlyphView(Glyph.speaker, size: 9, color: soft),
                              const SizedBox(width: 8),
                              Expanded(
                                child: progressBar(st.volume, scrub: true, fill: ink, track: const Color(0x40FFFFFF)),
                              ),
                              const SizedBox(width: 8),
                              GlyphView(Glyph.speaker, size: 12, color: ink),
                            ],
                          ),
                        );
                      } else if (s.mode == NowPlayingMode.rating) {
                        panel = SizedBox(
                          height: 26,
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('Rate  ', style: text(env.fontSize * 0.75, color: soft)),
                                stars(t.rating, ink, 13),
                              ],
                            ),
                          ),
                        );
                      } else {
                        panel = Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            progressBar(
                              pos.fraction,
                              scrub: s.mode == NowPlayingMode.scrub,
                              fill: ink,
                              track: const Color(0x40FFFFFF),
                            ),
                            const SizedBox(height: 2),
                            times(
                              pos,
                              text(
                                env.fontSize * 0.68,
                                weight: FontWeight.w500,
                                color: soft,
                              ).copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()]),
                            ),
                          ],
                        );
                      }
                      return panel;
                    },
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget coverFlow(CoverFlowScreen s) => CoverFlowView(screen: s, env: env, dark: _dark);
}

/// Specular edge of a glass shape: bright along the top, faint below.
class _RimPainter extends CustomPainter {
  _RimPainter({required this.radius, required this.dark});
  final BorderRadius radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(
      radius.toRRect(rect).deflate(0.4),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(dark ? 0x80FFFFFF : 0xFFFFFFFF), Color(dark ? 0x14FFFFFF : 0x40FFFFFF)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_RimPainter old) => old.radius != radius || old.dark != dark;
}
