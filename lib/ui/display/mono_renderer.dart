import 'package:flutter/widgets.dart';

import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import '../../playback/playback_state.dart';
import 'display_widgets.dart';
import 'renderer.dart';

/// Reflective grey-scale LCD (generations 1–4): pixel typeface, inverted
/// selection bar, outline scrollbar, text-only Now Playing with a diamond
/// scrubber. The four generations differ in tint, wheel and menus.
class MonoRenderer extends DisplayRenderer {
  const MonoRenderer(super.env);

  double get _glyph => 7;

  @override
  Widget titleBar(String title, PlaybackState playback) {
    return Container(
      height: p.titleBarHeight,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [c.titleTop, c.titleBottom], begin: Alignment.topCenter, end: Alignment.bottomCenter),
        border: Border(bottom: BorderSide(color: c.divider, width: 1)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(children: [
        SizedBox(width: 22, child: Align(alignment: Alignment.centerLeft, child: playIcon(playback, c.titleInk, _glyph))),
        Expanded(
          child: Text(title,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: env.text(size: p.titleFontSize, color: c.titleInk, weight: FontWeight.w700)),
        ),
        SizedBox(width: 22, child: Align(alignment: Alignment.centerRight, child: statusIcons(playback, c.titleInk, _glyph))),
      ]),
    );
  }

  @override
  Widget row(ListScreen s, int index, MenuRow? row, bool selected) {
    if (row == null) return const SizedBox.expand();
    final fg = selected ? c.highlightInk : (row.enabled ? c.ink : c.inkSoft);
    return Container(
      color: selected ? c.highlightTop : null,
      padding: const EdgeInsets.only(left: 4, right: 3),
      child: Row(children: [
        Expanded(
          child: Text(row.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: env.text(color: fg)),
        ),
        const SizedBox(width: 3),
        trailing(row, selected, fg, isPlaying: isNowPlayingRow(row)),
      ]),
    );
  }

  @override
  double get scrollbarWidth => 6;

  @override
  Widget scrollbar(int top, int visible, int total) => LayoutBuilder(builder: (context, box) {
        final h = box.maxHeight - 2;
        final thumb = (h * visible / total).clamp(6.0, h);
        final offset = total <= visible ? 0.0 : (h - thumb) * top / (total - visible);
        return Container(
          margin: const EdgeInsets.only(right: 1, top: 1, bottom: 1),
          decoration: BoxDecoration(border: Border.all(color: c.ink, width: 1)),
          child: Stack(children: [
            Positioned(top: offset, left: 0, right: 0, height: thumb - 2, child: ColoredBox(color: c.ink)),
          ]),
        );
      });

  @override
  Decoration highlightDecoration({bool rounded = false}) => BoxDecoration(color: c.highlightTop);

  @override
  Widget progressBar(double fraction, {required bool scrub}) => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        return SizedBox(
          height: 7,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: c.ink, width: 1)))),
            if (!scrub)
              Positioned(left: 1, top: 1, bottom: 1, width: ((w - 2) * fraction).clamp(0, w - 2), child: ColoredBox(color: c.progressFill)),
            if (scrub)
              Positioned(
                left: (w - 2) * fraction - 4,
                top: -1.5,
                child: Transform.rotate(angle: 0.785398, child: Container(width: 7, height: 7, color: c.ink)),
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
        final small = env.text(size: env.fontSize * 0.82, weight: FontWeight.w500);
        return Padding(
          padding: const EdgeInsets.fromLTRB(5, 3, 5, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${st.queueIndex + 1} of ${st.queueLength}', style: small),
            const Spacer(),
            Marquee(t.title, style: env.text(weight: FontWeight.w700), align: TextAlign.center),
            const SizedBox(height: 2),
            Marquee(t.artist, style: env.text(), align: TextAlign.center),
            const SizedBox(height: 2),
            Marquee(t.album, style: env.text(), align: TextAlign.center),
            const Spacer(),
            ValueListenableBuilder<PositionState>(
              valueListenable: pb.position,
              builder: (context, pos, _) {
                if (s.volumeVisible) return SizedBox(height: 20, child: Center(child: volume(st.volume)));
                if (s.mode == NowPlayingMode.rating) {
                  return SizedBox(height: 20, child: Center(child: stars(t.rating, c.ink, 7)));
                }
                return Column(children: [
                  progressBar(pos.fraction, scrub: s.mode == NowPlayingMode.scrub),
                  const SizedBox(height: 3),
                  times(pos, small),
                ]);
              },
            ),
          ]),
        );
      },
    );
  }

  @override
  Widget coverFlow(CoverFlowScreen s) {
    // Mono generations never shipped Cover Flow; show the album list form.
    final album = s.selectedAlbum;
    return Center(child: Text(album?.title ?? 'No albums', style: env.text()));
  }
}
