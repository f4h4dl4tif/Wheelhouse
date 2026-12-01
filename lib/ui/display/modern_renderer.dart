import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import '../../playback/playback_state.dart';
import 'cover_flow_view.dart';
import 'display_widgets.dart';
import 'glyphs.dart';
import 'renderer.dart';

/// Wheelhouse's original Modern Classic display: deep background, soft pill
/// selection, two-line rows with thumbnails, and a blurred-artwork Now
/// Playing screen.
class ModernRenderer extends DisplayRenderer {
  const ModernRenderer(super.env);

  @override
  Widget titleBar(String title, PlaybackState playback) => SizedBox(
        height: p.titleBarHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            SizedBox(width: 60, child: Align(alignment: Alignment.centerLeft, child: playIcon(playback, c.accent, 10))),
            Expanded(
              child: Text(title.toUpperCase(),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: env.text(size: p.titleFontSize * 0.86, color: c.inkSoft, weight: FontWeight.w600)
                      .copyWith(letterSpacing: 1.6)),
            ),
            SizedBox(width: 60, child: Align(alignment: Alignment.centerRight, child: statusIcons(playback, c.inkSoft, 10))),
          ]),
        ),
      );

  @override
  Decoration highlightDecoration({bool rounded = true}) => BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: LinearGradient(colors: [c.highlightTop, c.highlightBottom]),
        boxShadow: [BoxShadow(color: c.accent.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 2))],
      );

  @override
  Widget row(ListScreen s, int index, MenuRow? row, bool selected) {
    if (row == null) return const SizedBox.expand();
    final fg = selected ? c.highlightInk : (row.enabled ? c.ink : c.inkSoft);
    final twoLine = s.twoLine && row.detail != null;
    final hasArt = s.twoLine && row.artworkKey != null;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: selected ? highlightDecoration() : const BoxDecoration(),
      child: Row(children: [
        if (hasArt) ...[
          ArtworkView(artworkKey: row.artworkKey, size: env.rowHeight - 10, radius: 4, decodeWidth: 96),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: twoLine
              ? Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(row.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: env.text(size: env.fontSize * 0.86, color: fg, height: 1.1)),
                  Text(row.detail!, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: env.text(size: env.fontSize * 0.68, color: selected ? fg.withValues(alpha: 0.8) : c.inkSoft,
                          weight: FontWeight.w400, height: 1.1)),
                ])
              : Text(row.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: env.text(color: fg)),
        ),
        const SizedBox(width: 8),
        trailing(row, selected, fg, isPlaying: isNowPlayingRow(row)),
      ]),
    );
  }

  @override
  double get scrollbarWidth => 5;

  @override
  Widget scrollbar(int top, int visible, int total) => LayoutBuilder(builder: (context, box) {
        final h = box.maxHeight - 8;
        final thumb = (h * visible / total).clamp(14.0, h);
        final offset = total <= visible ? 0.0 : (h - thumb) * top / (total - visible);
        return Stack(children: [
          Positioned(
            top: 4 + offset,
            right: 1,
            width: 3,
            height: thumb,
            child: DecoratedBox(
              decoration: BoxDecoration(color: c.inkSoft.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(2)),
            ),
          ),
        ]);
      });

  @override
  Widget progressBar(double fraction, {required bool scrub}) => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        const h = 6.0;
        return SizedBox(
          height: 14,
          child: Stack(alignment: Alignment.centerLeft, clipBehavior: Clip.none, children: [
            Container(height: h, decoration: BoxDecoration(color: c.progressTrack, borderRadius: BorderRadius.circular(3))),
            Container(
              height: h,
              width: (w * fraction).clamp(h, w),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [c.highlightTop, c.highlightBottom]),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            if (scrub)
              Positioned(
                left: w * fraction - 7,
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF),
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: c.accent.withValues(alpha: 0.6), blurRadius: 6)],
                  ),
                ),
              ),
          ]),
        );
      });

  @override
  Widget nowPlaying(NowPlayingScreen s) {
    final pb = env.services.playback;
    return ValueListenableBuilder<PlaybackState>(
      valueListenable: pb.state,
      builder: (context, st, _) {
        final t = st.track;
        if (t == null) return emptyState('Nothing playing');
        final art = env.bodyHeight * 0.56;
        return Stack(children: [
          // Blurred artwork backdrop.
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: Opacity(
                opacity: 0.45,
                child: OverflowBox(
                  maxWidth: env.size.width * 1.3,
                  maxHeight: env.size.width * 1.3,
                  child: ArtworkView(artworkKey: t.artworkHash, size: env.size.width * 1.3, decodeWidth: 200),
                ),
              ),
            ),
          ),
          Positioned.fill(child: ColoredBox(color: c.background.withValues(alpha: 0.35))),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 12),
            child: Column(children: [
              Expanded(
                child: Row(children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: const [BoxShadow(color: Color(0xAA000000), blurRadius: 16, offset: Offset(0, 6))],
                    ),
                    child: ArtworkView(artworkKey: t.artworkHash, size: art, radius: 10, decodeWidth: 480),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${st.queueIndex + 1} OF ${st.queueLength}',
                          style: env.text(size: env.fontSize * 0.6, color: c.inkSoft, weight: FontWeight.w600)
                              .copyWith(letterSpacing: 1.2)),
                      const SizedBox(height: 6),
                      Marquee(t.title, style: env.text(size: env.fontSize * 1.08, weight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Marquee(t.artist, style: env.text(size: env.fontSize * 0.86, color: c.ink.withValues(alpha: 0.85))),
                      Marquee(t.album, style: env.text(size: env.fontSize * 0.8, color: c.inkSoft, weight: FontWeight.w400)),
                      const SizedBox(height: 8),
                      Row(children: [
                        stars(s.mode == NowPlayingMode.rating ? t.rating : t.rating, c.accent, 10),
                        if (t.isFavorite) ...[
                          const SizedBox(width: 8),
                          GlyphView(Glyph.heart, size: 11, color: c.accent),
                        ],
                      ]),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 10),
              ValueListenableBuilder<PositionState>(
                valueListenable: pb.position,
                builder: (context, pos, _) {
                  if (s.volumeVisible) return SizedBox(height: 32, child: Center(child: volume(st.volume)));
                  if (s.mode == NowPlayingMode.rating) {
                    return SizedBox(
                      height: 32,
                      child: Center(
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text('RATE  ', style: env.text(size: env.fontSize * 0.6, color: c.inkSoft)),
                          stars(t.rating, c.accent, 15),
                        ]),
                      ),
                    );
                  }
                  return Column(children: [
                    progressBar(pos.fraction, scrub: s.mode == NowPlayingMode.scrub),
                    const SizedBox(height: 4),
                    times(pos, env.text(size: env.fontSize * 0.62, color: c.inkSoft, weight: FontWeight.w600)),
                  ]);
                },
              ),
            ]),
          ),
        ]);
      },
    );
  }

  @override
  Widget coverFlow(CoverFlowScreen s) => CoverFlowView(screen: s, env: env, dark: true);
}
