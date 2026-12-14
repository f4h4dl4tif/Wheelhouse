import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';

/// How the virtual display is drawn. Each family is an independent renderer
/// with its own layout, typography and Now Playing screen.
enum ScreenFamily {
  /// Grey-scale reflective LCD, pixel typeface, inverted selection bar.
  mono,

  /// First colour era: white lists, glossy blue selection, status bar.
  color,

  /// Late colour era: split-screen menus with artwork slideshow, Cover Flow.
  classic,

  /// Original Wheelhouse design: dark high-contrast display.
  modern,

  /// Liquid Glass: translucent materials, system typeface, floating glass
  /// controls over content. Available for every model.
  glass,
}

/// Physical control style. Each behaves differently, not just looks so.
enum WheelKind {
  /// A wheel that physically turns (rotates under the finger) with four
  /// separate buttons around it.
  mechanical,

  /// A fixed touch-sensitive ring with four separate buttons around it.
  touch,

  /// A touch ring with a row of four touch buttons above it.
  touchButtonRow,

  /// A touch ring whose four compass points are also pressable buttons.
  click,
}

enum RootItem { music, playlists, coverFlow, search, extras, settings, shuffleSongs, nowPlaying, backlight, about }

enum MusicItem { coverFlow, playlists, artists, albums, songs, genres, composers, search }

/// A body colourway.
class BodyFinish {
  const BodyFinish({
    required this.name,
    required this.body,
    required this.bezel,
    required this.wheel,
    required this.wheelEdge,
    required this.wheelLabel,
    required this.center,
    required this.centerEdge,
    this.brushed = false,
    this.gloss = 0.0,
    this.backdrop = const Color(0xFF1B1D22),
    this.buttonGlow = const Color(0xFFFF5A36),
    this.glass = false,
    this.dark = false,
  });

  final String name;

  /// Liquid Glass body: translucent, refracting what is behind the window.
  final bool glass;

  /// Glass in dark appearance (labels and tints are light).
  final bool dark;

  /// Colours that fill a phone's whole screen. Glass has nothing behind it
  /// on a phone, so it becomes one opaque frosted surface edge to edge.
  List<Color> get screenFill => !glass
      ? body
      : dark
          ? const [Color(0xFF3A3A3C), Color(0xFF2C2C2E), Color(0xFF1C1C1E)]
          : const [Color(0xFFFFFFFF), Color(0xFFF2F2F7), Color(0xFFE5E5EA)];

  /// Vertical gradient stops for the front plate.
  final List<Color> body;
  final Color bezel;
  final Color wheel;
  final Color wheelEdge;
  final Color wheelLabel;
  final Color center;
  final Color centerEdge;

  /// Anodised-aluminium grain.
  final bool brushed;

  /// Strength of the glossy acrylic highlight (0..1).
  final double gloss;

  /// Window background around the device on large screens.
  final Color backdrop;

  /// Backlight colour of touch buttons (button-row generation).
  final Color buttonGlow;
}

/// Colours of the virtual display.
class DisplayPalette {
  const DisplayPalette({
    required this.background,
    required this.backgroundBottom,
    required this.ink,
    required this.inkSoft,
    required this.highlightTop,
    required this.highlightBottom,
    required this.highlightInk,
    required this.titleTop,
    required this.titleBottom,
    required this.titleInk,
    required this.divider,
    required this.progressFill,
    required this.progressTrack,
    this.backlightOff,
    this.pixelGrid = false,
    this.accent = const Color(0xFF3D8BFF),
  });

  final Color background;
  final Color backgroundBottom;
  final Color ink;
  final Color inkSoft;
  final Color highlightTop;
  final Color highlightBottom;
  final Color highlightInk;
  final Color titleTop;
  final Color titleBottom;
  final Color titleInk;
  final Color divider;
  final Color progressFill;
  final Color progressTrack;

  /// Display colour with the backlight off (reflective LCDs).
  final Color? backlightOff;
  final bool pixelGrid;
  final Color accent;
}

/// Positions are fractions of the device body (width for x/radii, height
/// for y), so every profile scales without distortion.
class DeviceGeometry {
  const DeviceGeometry({
    required this.aspect,
    required this.screen,
    required this.wheelCenterY,
    required this.wheelRadius,
    required this.centerRadius,
    required this.cornerRadius,
    this.buttonRowY,
    this.bezelPadding = 0.035,
    this.heightMm = 103.5,
  });

  /// Height of the real player in millimetres; the desktop window shows the
  /// device at this physical size.
  final double heightMm;

  /// Body width / height.
  final double aspect;

  /// Screen rectangle: left/top/width/height as fractions of body w/h.
  final Rect screen;
  final double wheelCenterY;

  /// Radii as a fraction of body width.
  final double wheelRadius;
  final double centerRadius;
  final double cornerRadius;

  /// Y (fraction of height) of the touch-button row, if any.
  final double? buttonRowY;
  final double bezelPadding;
}

class ThemeProfile {
  const ThemeProfile({
    required this.id,
    required this.name,
    required this.era,
    required this.blurb,
    required this.family,
    required this.wheel,
    required this.screenSize,
    required this.palette,
    required this.finishes,
    required this.geometry,
    required this.fontFamily,
    required this.fontSize,
    required this.titleFontSize,
    required this.rowHeight,
    required this.titleBarHeight,
    required this.rootItems,
    required this.musicItems,
    this.rootTitle = 'Wheelhouse',
    this.musicTitle = 'Music',
    this.fontWeight = FontWeight.w600,
    this.nowPlayingRating = true,
    this.splitScreenRoot = false,
    this.showScrollbar = true,
    this.twoLineSongs = false,
    this.hasStopwatch = false,
    this.transition = const Duration(milliseconds: 260),
    this.curve = Curves.easeOut,
    this.nowPlayingStyle = NowPlayingStyle.standard,
  });

  final String id;
  final String name;
  final String era;
  final String blurb;
  final ScreenFamily family;
  final WheelKind wheel;

  /// Native logical resolution of the display.
  final Size screenSize;
  final DisplayPalette palette;
  final List<BodyFinish> finishes;
  final DeviceGeometry geometry;
  final String fontFamily;
  final double fontSize;
  final double titleFontSize;
  final FontWeight fontWeight;
  final double rowHeight;
  final double titleBarHeight;
  final List<RootItem> rootItems;
  final List<MusicItem> musicItems;
  final String rootTitle;
  final String musicTitle;
  final bool nowPlayingRating;
  final bool splitScreenRoot;
  final bool showScrollbar;
  final bool twoLineSongs;
  final bool hasStopwatch;
  final Duration transition;
  final Curve curve;
  final NowPlayingStyle nowPlayingStyle;

  /// The model's real colourways followed by Liquid Glass.
  List<BodyFinish> get colours => [...finishes, liquidGlassFinish];

  /// Index of the Liquid Glass colour.
  int get glassVariant => finishes.length;

  BodyFinish finish(int variant) => colours[variant.clamp(0, colours.length - 1)];

  bool isGlass(int variant) => finish(variant).glass;

  /// This model rendered in Liquid Glass: same body shape, wheel and menus,
  /// with a Liquid Glass display that follows the system appearance.
  ThemeProfile liquidGlass({required bool dark}) {
    final w = 320.0;
    final h = (w * screenSize.height / screenSize.width).roundToDouble();
    return ThemeProfile(
      id: id,
      name: name,
      era: era,
      blurb: blurb,
      family: ScreenFamily.glass,
      wheel: wheel,
      screenSize: Size(w, h),
      palette: dark ? glassDarkPalette : glassLightPalette,
      finishes: finishes,
      geometry: geometry,
      fontFamily: 'CupertinoSystemText',
      fontSize: 15,
      titleFontSize: 15,
      fontWeight: FontWeight.w400,
      rowHeight: 30,
      titleBarHeight: 34,
      rootItems: rootItems,
      musicItems: musicItems,
      rootTitle: rootTitle,
      musicTitle: musicTitle,
      nowPlayingRating: nowPlayingRating,
      showScrollbar: true,
      twoLineSongs: true,
      hasStopwatch: hasStopwatch,
      transition: const Duration(milliseconds: 350),
      curve: const Cubic(0.32, 0.72, 0, 1),
    );
  }

  /// Number of list rows that fit on the display.
  int visibleRows({bool largeText = false}) {
    final rh = largeText ? rowHeight * 1.3 : rowHeight;
    return ((screenSize.height - titleBarHeight) / rh).floor().clamp(3, 20);
  }
}

/// Variations of Now Playing within a family.
enum NowPlayingStyle {
  standard,

  /// Artwork with a mirrored reflection beneath it.
  reflection,

  /// Large flat artwork with a counter above the text.
  flat,
}

/// The Liquid Glass colour shared by every model. The shell swaps in the
/// light or dark version to follow the system appearance.
const liquidGlassFinish = BodyFinish(
  name: 'Liquid Glass',
  body: [Color(0x14FFFFFF), Color(0x0AFFFFFF)],
  bezel: Color(0xFF000000),
  wheel: Color(0x26FFFFFF),
  wheelEdge: Color(0x59FFFFFF),
  wheelLabel: Color(0xD9000000),
  center: Color(0x33FFFFFF),
  centerEdge: Color(0x66FFFFFF),
  backdrop: Color(0xFF1C1C1E),
  buttonGlow: Color(0xFF0A84FF),
  glass: true,
);

const liquidGlassDarkFinish = BodyFinish(
  name: 'Liquid Glass',
  body: [Color(0x1FFFFFFF), Color(0x0DFFFFFF)],
  bezel: Color(0xFF000000),
  wheel: Color(0x1FFFFFFF),
  wheelEdge: Color(0x40FFFFFF),
  wheelLabel: Color(0xF2FFFFFF),
  center: Color(0x29FFFFFF),
  centerEdge: Color(0x4DFFFFFF),
  backdrop: Color(0xFF000000),
  buttonGlow: Color(0xFF0A84FF),
  glass: true,
  dark: true,
);

/// System colours of the Liquid Glass display (light appearance).
const glassLightPalette = DisplayPalette(
  background: Color(0xFFF2F2F7),
  backgroundBottom: Color(0xFFE5E5EA),
  ink: Color(0xFF000000),
  inkSoft: Color(0x993C3C43),
  highlightTop: Color(0xB3FFFFFF),
  highlightBottom: Color(0x80FFFFFF),
  highlightInk: Color(0xFF000000),
  titleTop: Color(0x00FFFFFF),
  titleBottom: Color(0x00FFFFFF),
  titleInk: Color(0xFF000000),
  divider: Color(0x4A3C3C43),
  progressFill: Color(0xFF000000),
  progressTrack: Color(0x293C3C43),
  accent: Color(0xFFFA2D48),
);

/// System colours of the Liquid Glass display (dark appearance).
const glassDarkPalette = DisplayPalette(
  background: Color(0xFF000000),
  backgroundBottom: Color(0xFF1C1C1E),
  ink: Color(0xFFFFFFFF),
  inkSoft: Color(0x99EBEBF5),
  highlightTop: Color(0x40FFFFFF),
  highlightBottom: Color(0x26FFFFFF),
  highlightInk: Color(0xFFFFFFFF),
  titleTop: Color(0x00000000),
  titleBottom: Color(0x00000000),
  titleInk: Color(0xFFFFFFFF),
  divider: Color(0x5C545458),
  progressFill: Color(0xFFFFFFFF),
  progressTrack: Color(0x3DEBEBF5),
  accent: Color(0xFFFF375F),
);
