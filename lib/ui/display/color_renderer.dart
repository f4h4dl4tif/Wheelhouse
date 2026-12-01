import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import '../../playback/playback_state.dart';
import '../../themes/theme_profile.dart';
import 'cover_flow_view.dart';
import 'display_widgets.dart';
import 'glyphs.dart';
import 'renderer.dart';

/// First colour era (generation 5): white lists, glossy blue selection,
/// silver status bar, artwork-left Now Playing with a glossy progress bar.
class ColorRenderer extends DisplayRenderer {
  const ColorRenderer(super.env);

  double get glyph => 10;

  @override
  Widget titleBar(String title, PlaybackState playback) => Container(
        height: p.titleBarHeight,
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c.titleTop, c.titleBottom]),
          border: Border(bottom: BorderSide(color: c.divider, width: 0.8)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: Row(children: [
          SizedBox(width: 44, child: Align(alignment: Alignment.centerLeft, child: playIcon(playback, const Color(0xFF2B2F36), glyph))),
          Expanded(
            child: Text(title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: env.text(size: p.titleFontSize, color: c.titleInk, weight: FontWeight.w700)),
          ),
          SizedBox(width: 44, child: Align(alignment: Alignment.centerRight, child: statusIcons(playback, const Color(0xFF2B2F36), glyph))),
        ]),
      );

  /// Glossy pill-less selection with a bright upper half.
  @override
  Decoration highlightDecoration({bool rounded = false}) => BoxDecoration(
        borderRadius: rounded ? BorderRadius.circular(4) : null,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.5, 0.5, 1],
          colors: [
            Color.lerp(c.highlightTop, const Color(0xFFFFFFFF), 0.22)!,
            c.highlightTop,
            Color.lerp(c.highlightTop, c.highlightBottom, 0.55)!,
            c.highlightBottom,
          ],
        ),
      );

  @override
  Widget row(ListScreen s, int index, MenuRow? row, bool selected) {
    if (row == null) return const SizedBox.expand();
    final fg = selected ? c.highlightInk : (row.enabled ? c.ink : c.inkSoft);
    return Container(
      decoration: selected ? highlightDecoration() : null,
      padding: const EdgeInsets.only(left: 9, right: 8),
      child: Row(children: [
        Expanded(
          child: Text(row.label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: env.text(color: fg, weight: selected ? FontWeight.w700 : p.fontWeight)),
        ),
        const SizedBox(width: 6),
        trailing(row, selected, fg, isPlaying: isNowPlayingRow(row)),
      ]),
    );
  }

  @override
  double get scrollbarWidth => 7;

  @override
  Widget scrollbar(int top, int visible, int total) => LayoutBuilder(builder: (context, box) {
        final h = box.maxHeight;
        final thumb = (h * visible / total).clamp(10.0, h);
        final offset = total <= visible ? 0.0 : (h - thumb) * top / (total - visible);
        return Container(
          color: const Color(0xFFE4E7EB),
          child: Stack(children: [
            Positioned(
              top: offset,
              left: 1,
              right: 1,
              height: thumb,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  gradient: const LinearGradient(colors: [Color(0xFF9AA2AD), Color(0xFF6E7784)]),
                ),
              ),
            ),
          ]),
        );
      });

  @override
  Widget progressBar(double fraction, {required bool scrub}) => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        const h = 10.0;
        return SizedBox(
          height: h,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.progressTrack,
                  borderRadius: BorderRadius.circular(h / 2),
                  border: Border.all(color: const Color(0x33000000), width: 0.6),
                ),
              ),
            ),
            if (!scrub)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: (w * fraction).clamp(h, w),
                child: DecoratedBox(decoration: highlightDecoration().copyWithRadius(h / 2)),
              ),
            if (scrub)
              Positioned(
                left: w * fraction - h * 0.7,
                top: -h * 0.2,
                child: Transform.rotate(
                  angle: 0.785398,
                  child: Container(
                    width: h * 1.4,
                    height: h * 1.4,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [c.highlightTop, c.highlightBottom]),
                      border: Border.all(color: const Color(0xFFFFFFFF), width: 1),
                    ),
                  ),
                ),
              ),
          ]),
        );
      });

  double get artSize => env.bodyHeight * 0.55;

  Widget artwork(String? key) => DecoratedBox(
        decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 2))]),
        child: ArtworkView(artworkKey: key, size: artSize, decodeWidth: 420),
      );

  @override
  Widget nowPlaying(NowPlayingScreen s) {
    final pb = env.services.playback;
    return ValueListenableBuilder<PlaybackState>(
      valueListenable: pb.state,
      builder: (context, st, _) {
        final t = st.track;
        if (t == null) return emptyState('Nothing playing');
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Column(children: [
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                artwork(t.artworkHash),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${st.queueIndex + 1} of ${st.queueLength}', style: env.text(size: env.fontSize * 0.72, color: c.inkSoft)),
                    const SizedBox(height: 4),
                    Marquee(t.title, style: env.text(weight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Marquee(t.artist, style: env.text(size: env.fontSize * 0.88, weight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Marquee(t.album, style: env.text(size: env.fontSize * 0.88, color: c.inkSoft, weight: FontWeight.w500)),
                    if (t.rating > 0 && s.mode != NowPlayingMode.rating) ...[
                      const SizedBox(height: 5),
                      stars(t.rating, c.inkSoft, 8),
                    ],
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            _transport(s, st, t.rating),
          ]),
        );
      },
    );
  }

  Widget _transport(NowPlayingScreen s, PlaybackState st, int rating) {
    final pb = env.services.playback;
    return ValueListenableBuilder<PositionState>(
      valueListenable: pb.position,
      builder: (context, pos, _) {
        if (s.volumeVisible) return SizedBox(height: 26, child: Center(child: volume(st.volume)));
        if (s.mode == NowPlayingMode.rating) {
          return SizedBox(height: 26, child: Center(child: stars(rating, c.ink, 12)));
        }
        return Column(children: [
          progressBar(pos.fraction, scrub: s.mode == NowPlayingMode.scrub),
          const SizedBox(height: 4),
          times(pos, env.text(size: env.fontSize * 0.72, weight: FontWeight.w600)),
        ]);
      },
    );
  }

  @override
  Widget coverFlow(CoverFlowScreen s) => CoverFlowView(screen: s, env: env);
}

extension on Decoration {
  Decoration copyWithRadius(double r) {
    final d = this;
    if (d is BoxDecoration) return d.copyWith(borderRadius: BorderRadius.circular(r));
    return d;
  }
}

/// Late colour era (generations 6–7): darker status bar, crisper gloss,
/// split-screen main menus with an artwork slideshow, Cover Flow, and
/// Now Playing with reflected (gen 6) or large flat (gen 7) artwork.
class ClassicRenderer extends ColorRenderer {
  const ClassicRenderer(super.env);

  bool get _gen7 => p.nowPlayingStyle == NowPlayingStyle.flat;

  @override
  Decoration highlightDecoration({bool rounded = false}) {
    if (!_gen7) return super.highlightDecoration(rounded: rounded);
    // Gen 7: flatter fill with a thin bright top edge.
    return BoxDecoration(
      borderRadius: rounded ? BorderRadius.circular(4) : null,
      border: const Border(top: BorderSide(color: Color(0x66FFFFFF), width: 1)),
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [c.highlightTop, c.highlightBottom],
      ),
    );
  }

  @override
  Widget list(ListScreen s) {
    if (!s.splitArtwork) return super.list(s);
    final half = env.size.width / 2;
    return Row(children: [
      SizedBox(width: half, child: super.list(s)),
      Container(width: 1, color: const Color(0x22000000)),
      Expanded(child: _SplitArtwork(env: env, screen: s, crossfadeOnly: _gen7, size: Size(half - 1, env.bodyHeight))),
    ]);
  }

  @override
  double get artSize => _gen7 ? env.bodyHeight * 0.66 : env.bodyHeight * 0.5;

  @override
  Widget artwork(String? key) {
    final art = super.artwork(key);
    if (_gen7) return art;
    // Gen 6: slight turn with a mirrored reflection.
    final size = artSize;
    return SizedBox(
      width: size,
      height: size * 1.3,
      child: Transform(
        alignment: Alignment.centerRight,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.0025)
          ..rotateY(0.28),
        child: Column(children: [
          art,
          Reflection(size: Size.square(size), child: ArtworkView(artworkKey: key, size: size, decodeWidth: 420)),
        ]),
      ),
    );
  }

  @override
  Widget statusIcons(PlaybackState playback, Color color, double size) {
    if (!_gen7 || playback.shuffle || playback.repeat.name != 'off') {
      return super.statusIcons(playback, color, size);
    }
    // Gen 7 shows the time in the status bar when no mode is active.
    return StreamBuilder<DateTime>(
      stream: Stream.periodic(const Duration(seconds: 15), (_) => DateTime.now()),
      initialData: DateTime.now(),
      builder: (context, snap) {
        final t = snap.data!;
        final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
        return Text('$h:${t.minute.toString().padLeft(2, '0')}',
            style: env.text(size: p.titleFontSize * 0.82, color: color, weight: FontWeight.w700));
      },
    );
  }
}

class _SplitArtwork extends StatefulWidget {
  const _SplitArtwork({required this.env, required this.screen, required this.size, required this.crossfadeOnly});
  final DisplayEnv env;
  final ListScreen screen;
  final Size size;
  final bool crossfadeOnly;

  @override
  State<_SplitArtwork> createState() => _SplitArtworkState();
}

class _SplitArtworkState extends State<_SplitArtwork> {
  List<String> _keys = const [];
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = widget.env.services.scanner.libraryChanged.listen((_) => _load());
  }

  Future<void> _load() async {
    final keys = await widget.env.services.library.randomArtworkHashes(24);
    if (mounted) setState(() => _keys = keys);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.screen.selectedRow;
    final st = widget.env.services.playback.state.value;
    final showNowPlaying = row?.label == 'Now Playing' && st.track != null;
    if (showNowPlaying || (_keys.isEmpty && st.track?.artworkHash != null)) {
      return Center(
        child: ArtworkView(artworkKey: st.track?.artworkHash, size: widget.size.width * 0.8, decodeWidth: 360),
      );
    }
    if (_keys.isEmpty) {
      return Center(
        child: GlyphView(Glyph.speaker, size: widget.size.width * 0.3, color: const Color(0x22000000)),
      );
    }
    return KenBurnsSlideshow(keys: _keys, size: widget.size, crossfadeOnly: widget.crossfadeOnly);
  }
}
