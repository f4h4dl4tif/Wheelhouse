import 'package:flutter/widgets.dart';

import '../../app/services.dart';
import '../../core/format.dart';
import '../../data/models/library_models.dart';
import '../../navigation/extra_screens.dart';
import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import '../../navigation/wheel_input.dart';
import '../../playback/playback_state.dart';
import '../../themes/theme_profile.dart';
import 'glyphs.dart';

/// Everything a renderer needs to draw one frame of the display.
class DisplayEnv {
  const DisplayEnv({
    required this.profile,
    required this.services,
    required this.largeText,
    required this.touchNavigation,
    required this.input,
  });

  final ThemeProfile profile;
  final AppServices services;
  final bool largeText;
  final bool touchNavigation;
  final void Function(WheelInput input) input;

  DisplayPalette get c => profile.palette;
  Size get size => profile.screenSize;
  double get rowHeight => largeText ? profile.rowHeight * 1.3 : profile.rowHeight;
  double get fontSize => largeText ? profile.fontSize * 1.22 : profile.fontSize;
  double get bodyHeight => size.height - profile.titleBarHeight;
  int get visibleRows => (bodyHeight / rowHeight).floor().clamp(3, 20);
  bool get pixel => profile.family == ScreenFamily.mono;

  TextStyle text({double? size, FontWeight? weight, Color? color, double? height}) {
    final w = weight ?? profile.fontWeight;
    return TextStyle(
      fontFamily: profile.fontFamily,
      fontSize: size ?? fontSize,
      fontWeight: w,
      fontVariations: [FontVariation('wght', w.value.toDouble())],
      color: color ?? c.ink,
      height: height ?? 1.15,
      letterSpacing: profile.family == ScreenFamily.mono ? 0.1 : 0,
      decoration: TextDecoration.none,
    );
  }
}

/// Shared structure for all display families. Subclasses override the
/// building blocks that give each era its own character.
abstract class DisplayRenderer {
  const DisplayRenderer(this.env);
  final DisplayEnv env;

  ThemeProfile get p => env.profile;
  DisplayPalette get c => env.c;

  // ------------------------------------------------------------ chrome

  Decoration background() => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [c.background, c.backgroundBottom],
        ),
      );

  Widget titleBar(String title, PlaybackState playback);

  /// Status indicators shown at the right of the title bar.
  Widget statusIcons(PlaybackState playback, Color color, double size) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (playback.shuffle) ...[GlyphView(Glyph.shuffle, size: size, color: color, pixel: env.pixel), SizedBox(width: size * 0.4)],
      if (playback.repeat.name != 'off')
        GlyphView(playback.repeat.name == 'one' ? Glyph.repeatOne : Glyph.repeat, size: size, color: color, pixel: env.pixel),
    ]);
  }

  Widget playIcon(PlaybackState playback, Color color, double size) {
    if (!playback.hasTrack) return SizedBox(width: size);
    return GlyphView(playback.playing ? Glyph.play : Glyph.pause, size: size, color: color, pixel: env.pixel);
  }

  // ------------------------------------------------------------ screens

  Widget screen(WheelScreen s) => switch (s) {
        ThemePickerScreen() => list(s),
        ReorderScreen() => list(s),
        ListScreen() => list(s),
        NowPlayingScreen() => nowPlaying(s),
        CoverFlowScreen() => coverFlow(s),
        StopwatchScreen() => stopwatch(s),
        ClockScreen() => clock(),
        TextEntryScreen() => textEntry(s),
        SliderScreen() => slider(s),
        InfoScreen() => info(s),
        _ => const SizedBox.shrink(),
      };

  Widget list(ListScreen s) {
    final rows = env.visibleRows;
    s.setViewport(rows);
    if (!s.source.ready) return const SizedBox.expand();
    if (s.source.count == 0) return emptyState(s.emptyMessage);
    final end = (s.top + rows).clamp(0, s.source.count);
    final showBar = p.showScrollbar && s.source.count > rows;
    return Stack(children: [
      Positioned.fill(
        right: showBar ? scrollbarWidth : 0,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = s.top; i < end; i++)
              _tappable(i, SizedBox(height: env.rowHeight, child: row(s, i, s.source.rowAt(i), i == s.selected))),
          ],
        ),
      ),
      if (showBar)
        Positioned(right: 0, top: 0, bottom: 0, width: scrollbarWidth, child: scrollbar(s.top, rows, s.source.count)),
      if (s.letter != null) Center(child: letterOverlay(s.letter!)),
    ]);
  }

  Widget _tappable(int index, Widget child) {
    if (!env.touchNavigation) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => env.input(TapRowInput(index)),
      child: Semantics(button: true, child: child),
    );
  }

  double get scrollbarWidth => 6;

  Widget scrollbar(int top, int visible, int total);

  Widget row(ListScreen s, int index, MenuRow? row, bool selected);

  Widget emptyState(String message) => Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(message, textAlign: TextAlign.center, style: env.text(color: c.inkSoft)),
        ),
      );

  Widget letterOverlay(String letter) => Container(
        width: env.rowHeight * 2.4,
        height: env.rowHeight * 2.4,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.ink.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(env.pixel ? 0 : env.rowHeight * 0.4),
        ),
        child: Text(letter, style: env.text(size: env.rowHeight * 1.5, color: c.background, weight: FontWeight.w700)),
      );

  /// Right-side adornment of a row.
  Widget trailing(MenuRow row, bool selected, Color color, {bool isPlaying = false}) {
    final size = env.fontSize * 0.62;
    if (isPlaying || row.trailing == RowTrailing.nowPlaying) {
      return GlyphView(Glyph.speaker, size: size * 1.2, color: color, pixel: env.pixel);
    }
    final value = row.value;
    final widgets = <Widget>[
      if (value != null)
        Flexible(
          child: Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: env.text(color: selected ? color : c.inkSoft, size: env.fontSize * 0.88)),
        ),
      if (row.trailing == RowTrailing.chevron) ...[
        if (value != null) SizedBox(width: size * 0.6),
        GlyphView(Glyph.chevron, size: size, color: selected ? color : c.inkSoft, pixel: env.pixel),
      ],
      if (row.trailing == RowTrailing.check) GlyphView(Glyph.check, size: size * 1.1, color: color, pixel: env.pixel),
    ];
    return Row(mainAxisSize: MainAxisSize.min, children: widgets);
  }

  bool isNowPlayingRow(MenuRow? row) {
    final payload = row?.payload;
    final current = env.services.playback.state.value.track;
    return current != null && payload is Track && payload.id == current.id;
  }

  // ------------------------------------------------------------ others

  Widget nowPlaying(NowPlayingScreen s);
  Widget coverFlow(CoverFlowScreen s);

  Widget info(InfoScreen s) {
    final rows = env.visibleRows;
    final lines = s.lines.skip(s.offset).take(rows).toList();
    return Column(children: [
      for (final (label, value) in lines)
        SizedBox(
          height: env.rowHeight,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: env.fontSize * 0.45),
            child: Row(children: [
              if (label.isNotEmpty)
                Text(label, style: env.text(size: env.fontSize * 0.9)),
              if (label.isNotEmpty) const SizedBox(width: 6),
              Expanded(
                child: Text(value,
                    maxLines: 1,
                    textAlign: label.isEmpty ? TextAlign.center : TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: env.text(size: env.fontSize * 0.9, color: c.inkSoft, weight: FontWeight.w500)),
              ),
            ]),
          ),
        ),
    ]);
  }

  Widget clock() => StreamBuilder<DateTime>(
        stream: Stream.periodic(const Duration(seconds: 1), (_) => DateTime.now()),
        initialData: DateTime.now(),
        builder: (context, snap) {
          final t = snap.data!;
          final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
          final time = '$h:${t.minute.toString().padLeft(2, '0')}';
          const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
          const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
            'October', 'November', 'December'];
          return Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(time, style: env.text(size: env.bodyHeight * 0.36, weight: FontWeight.w700)),
              Text(t.hour < 12 ? 'AM' : 'PM', style: env.text(size: env.fontSize * 0.85, color: c.inkSoft)),
              SizedBox(height: env.rowHeight * 0.3),
              Text('${days[t.weekday - 1]}, ${months[t.month - 1]} ${t.day}', style: env.text(size: env.fontSize * 0.9)),
            ]),
          );
        },
      );

  Widget stopwatch(StopwatchScreen s) {
    String fmt(Duration d) {
      final cs = (d.inMilliseconds ~/ 10) % 100;
      return '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}.'
          '${cs.toString().padLeft(2, '0')}';
    }

    return Column(children: [
      SizedBox(height: env.rowHeight * 0.4),
      Text(fmt(s.elapsed), style: env.text(size: env.bodyHeight * 0.22, weight: FontWeight.w700)),
      Text(s.running ? 'Select: stop · Wheel: lap' : 'Select: start · Hold: reset',
          style: env.text(size: env.fontSize * 0.7, color: c.inkSoft)),
      SizedBox(height: env.rowHeight * 0.3),
      for (var i = 0; i < s.laps.length && i < env.visibleRows - 3; i++)
        Text('Lap ${s.laps.length - i}   ${fmt(s.laps[i])}', style: env.text(size: env.fontSize * 0.85)),
    ]);
  }

  Widget textEntry(TextEntryScreen s) {
    final chars = TextEntryScreen.characters;
    final visible = 9;
    final half = visible ~/ 2;
    return Column(children: [
      SizedBox(height: env.rowHeight * 0.35),
      Container(
        margin: EdgeInsets.symmetric(horizontal: env.fontSize * 0.5),
        padding: EdgeInsets.symmetric(horizontal: env.fontSize * 0.4, vertical: env.fontSize * 0.2),
        decoration: BoxDecoration(
          border: Border.all(color: c.ink, width: env.pixel ? 1 : 1.2),
          borderRadius: BorderRadius.circular(env.pixel ? 0 : 4),
        ),
        child: Row(children: [
          Expanded(
            child: Text(s.text.isEmpty ? ' ' : s.text,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: env.text()),
          ),
          Container(width: 2, height: env.fontSize, color: c.ink),
        ]),
      ),
      SizedBox(height: env.rowHeight * 0.25),
      Text(s.status ?? 'Turn to choose · Select to add', style: env.text(size: env.fontSize * 0.75, color: c.inkSoft)),
      const Spacer(),
      SizedBox(
        height: env.rowHeight * 1.4,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var k = -half; k <= half; k++)
            Builder(builder: (context) {
              final ch = chars[(s.cursor + k) % chars.length];
              final selected = k == 0;
              final label = ch == TextEntryScreen.done ? s.doneLabel : ch;
              return Container(
                constraints: BoxConstraints(minWidth: env.fontSize * 1.25),
                padding: EdgeInsets.symmetric(horizontal: env.fontSize * 0.2),
                alignment: Alignment.center,
                decoration: selected ? highlightDecoration(rounded: true) : null,
                child: Text(label,
                    style: env.text(
                      size: env.fontSize * (selected ? 1.1 : 0.95),
                      color: selected ? c.highlightInk : c.ink.withValues(alpha: 1 - k.abs() * 0.15),
                      weight: selected ? FontWeight.w700 : null,
                    )),
              );
            }),
        ]),
      ),
      SizedBox(height: env.rowHeight * 0.3),
    ]);
  }

  Widget slider(SliderScreen s) => Column(children: [
        const Spacer(),
        Text(s.format(s.value), style: env.text(size: env.fontSize * 1.4, weight: FontWeight.w700)),
        SizedBox(height: env.rowHeight * 0.5),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: env.fontSize),
          child: progressBar(s.fraction, scrub: false),
        ),
        SizedBox(height: env.rowHeight * 0.4),
        Text('Turn the wheel to adjust', style: env.text(size: env.fontSize * 0.75, color: c.inkSoft)),
        const Spacer(),
      ]);

  Decoration highlightDecoration({bool rounded = false});

  Widget progressBar(double fraction, {required bool scrub});

  /// Elapsed / remaining time labels.
  Widget times(PositionState pos, TextStyle style) => Row(children: [
        Text(formatClock(pos.position), style: style),
        const Spacer(),
        Text(formatRemaining(pos.position, pos.duration), style: style),
      ]);

  /// Stars for rating mode: filled stars then dots.
  Widget stars(int count, Color color, double size) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < 5; i++)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: size * 0.15),
            child: GlyphView(i < count ? Glyph.star : Glyph.dot, size: size, color: color, pixel: env.pixel),
          ),
      ]);

  /// Volume bar shown while the wheel adjusts volume on Now Playing.
  Widget volume(double v) => Row(children: [
        GlyphView(Glyph.speaker, size: env.fontSize * 0.7, color: c.inkSoft, pixel: env.pixel),
        SizedBox(width: env.fontSize * 0.4),
        Expanded(child: progressBar(v, scrub: false)),
        SizedBox(width: env.fontSize * 0.4),
        GlyphView(Glyph.speaker, size: env.fontSize * 0.95, color: c.ink, pixel: env.pixel),
      ]);
}
