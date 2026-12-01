import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/library_models.dart';
import 'list_source.dart';
import 'wheel_input.dart';

/// Base class for every screen shown on the virtual display. Screens hold
/// navigation state only; themes decide how they look.
abstract class WheelScreen extends ChangeNotifier {
  WheelScreen(this.title);

  String title;

  /// Set by the navigator when pushed.
  void Function(WheelScreen screen)? push;
  void Function()? pop;

  /// Returns true when the input was consumed.
  bool handle(WheelInput input);

  void onEnter() {}
  void onExit() {}

  /// Disposed when popped off the stack.
  bool _disposed = false;
  bool get isDisposed => _disposed;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void changed() {
    if (!_disposed) notifyListeners();
  }
}

typedef RowAction = FutureOr<void> Function(ListScreen screen, int index, MenuRow? row);

/// The workhorse: a scrolling menu over any [ListSource].
class ListScreen extends WheelScreen {
  ListScreen({
    required String title,
    required this.source,
    this.onSelect,
    this.onHold,
    this.splitArtwork = false,
    int initialIndex = 0,
    this.emptyMessage = 'No items',
    this.twoLine = false,
    this.ownsSource = true,
  })  : selected = initialIndex,
        super(title) {
    source.addListener(_onSource);
  }

  final ListSource source;
  final RowAction? onSelect;
  final RowAction? onHold;

  /// Main menus in split-screen themes show artwork beside the list.
  final bool splitArtwork;
  final String emptyMessage;

  /// Song lists may show the artist as a second line in roomy themes.
  final bool twoLine;
  final bool ownsSource;

  int selected;
  int top = 0;
  int viewport = 6;

  String? letter;
  Timer? _letterTimer;

  MenuRow? get selectedRow => source.rowAt(selected);

  void _onSource() {
    if (selected >= source.count && source.count > 0) selected = source.count - 1;
    _ensureVisible();
    changed();
  }

  void setViewport(int rows) {
    if (rows == viewport || rows <= 0) return;
    viewport = rows;
    _ensureVisible();
  }

  void _ensureVisible() {
    if (selected < top) top = selected;
    if (selected >= top + viewport) top = selected - viewport + 1;
    final maxTop = (source.count - viewport).clamp(0, 1 << 30);
    top = top.clamp(0, maxTop);
  }

  void select(int index, {bool showLetter = false}) {
    if (source.count == 0) return;
    final next = index.clamp(0, source.count - 1);
    if (next == selected) return;
    selected = next;
    _ensureVisible();
    final s = source;
    if (s is PagedListSource) s.prefetchAround(selected);
    if (s is CompositeListSource && s.body is PagedListSource) {
      (s.body as PagedListSource).prefetchAround((selected - s.prefix.length).clamp(0, 1 << 30));
    }
    if (showLetter) {
      letter = selectedRow?.sortLetter;
      _letterTimer?.cancel();
      _letterTimer = Timer(const Duration(milliseconds: 700), () {
        letter = null;
        changed();
      });
    }
    changed();
  }

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case ScrollInput(:final steps):
        select(selected + steps, showLetter: steps.abs() > 1);
        return true;
      case SelectInput():
        final row = selectedRow;
        if (row != null && !row.enabled) return true;
        unawaited(Future.sync(() => onSelect?.call(this, selected, row)));
        return true;
      case SelectHoldInput():
        if (onHold == null) return false;
        unawaited(Future.sync(() => onHold!.call(this, selected, selectedRow)));
        return true;
      case TapRowInput(:final index):
        if (index < 0 || index >= source.count) return true;
        select(index);
        final row = selectedRow;
        if (row != null && !row.enabled) return true;
        unawaited(Future.sync(() => onSelect?.call(this, selected, row)));
        return true;
      case CharacterInput(:final character):
        unawaited(source.indexForLetter(character).then((i) {
          if (i != null && !isDisposed) select(i, showLetter: true);
        }));
        return true;
      default:
        return false;
    }
  }

  @override
  void dispose() {
    _letterTimer?.cancel();
    source.removeListener(_onSource);
    if (ownsSource) source.dispose();
    super.dispose();
  }
}

enum NowPlayingMode { progress, scrub, rating }

/// Now Playing. The wheel controls volume; the centre button cycles through
/// scrubbing and (where the generation had it) rating.
class NowPlayingScreen extends WheelScreen {
  NowPlayingScreen({
    required this.onVolume,
    required this.onScrub,
    required this.onRate,
    required this.allowRating,
    this.onHold,
  }) : super('Now Playing');

  final void Function(int steps) onVolume;
  final void Function(int steps) onScrub;
  final void Function(int stars) onRate;
  final bool allowRating;
  final VoidCallback? onHold;

  NowPlayingMode mode = NowPlayingMode.progress;
  bool volumeVisible = false;
  int pendingStars = 0;
  Timer? _revert;
  Timer? _volumeTimer;

  void _armRevert() {
    _revert?.cancel();
    _revert = Timer(const Duration(seconds: 4), () {
      mode = NowPlayingMode.progress;
      changed();
    });
  }

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case ScrollInput(:final steps):
        switch (mode) {
          case NowPlayingMode.progress:
            onVolume(steps);
            volumeVisible = true;
            _volumeTimer?.cancel();
            _volumeTimer = Timer(const Duration(milliseconds: 1600), () {
              volumeVisible = false;
              changed();
            });
          case NowPlayingMode.scrub:
            onScrub(steps);
            _armRevert();
          case NowPlayingMode.rating:
            pendingStars = (pendingStars + steps.sign).clamp(0, 5);
            onRate(pendingStars);
            _armRevert();
        }
        changed();
        return true;
      case SelectInput() || TapRowInput():
        mode = switch (mode) {
          NowPlayingMode.progress => NowPlayingMode.scrub,
          NowPlayingMode.scrub => allowRating ? NowPlayingMode.rating : NowPlayingMode.progress,
          NowPlayingMode.rating => NowPlayingMode.progress,
        };
        volumeVisible = false;
        if (mode == NowPlayingMode.progress) {
          _revert?.cancel();
        } else {
          _armRevert();
        }
        changed();
        return true;
      case SelectHoldInput():
        onHold?.call();
        return onHold != null;
      default:
        return false;
    }
  }

  @override
  void onExit() {
    mode = NowPlayingMode.progress;
    volumeVisible = false;
  }

  @override
  void dispose() {
    _revert?.cancel();
    _volumeTimer?.cancel();
    super.dispose();
  }
}

/// Album browsing with a flip to the selected album's tracks.
class CoverFlowScreen extends WheelScreen {
  CoverFlowScreen({
    required this.albums,
    required this.tracksFor,
    required this.onPlay,
  }) : super('Cover Flow') {
    albums.addListener(changed);
  }

  final PagedListSource<AlbumEntry> albums;
  final PagedListSource<Track> Function(AlbumEntry album) tracksFor;
  final void Function(AlbumEntry album, int trackIndex) onPlay;

  int selected = 0;
  bool flipped = false;
  PagedListSource<Track>? tracks;
  int trackSelected = 0;

  AlbumEntry? get selectedAlbum => albums.itemAt(selected);

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case ScrollInput(:final steps):
        if (flipped) {
          final n = tracks?.count ?? 0;
          if (n > 0) trackSelected = (trackSelected + steps.sign).clamp(0, n - 1);
        } else if (albums.count > 0) {
          selected = (selected + steps).clamp(0, albums.count - 1);
          albums.prefetchAround(selected);
        }
        changed();
        return true;
      case SelectInput() || TapRowInput():
        final album = selectedAlbum;
        if (album == null) return true;
        if (!flipped) {
          tracks?.removeListener(changed);
          tracks?.dispose();
          tracks = tracksFor(album)..addListener(changed);
          trackSelected = 0;
          flipped = true;
        } else {
          onPlay(album, trackSelected);
        }
        changed();
        return true;
      case MenuInput():
        if (flipped) {
          flipped = false;
          changed();
          return true;
        }
        return false;
      case CharacterInput(:final character):
        unawaited(albums.indexForLetter(character).then((i) {
          if (i != null && !isDisposed) {
            selected = i;
            changed();
          }
        }));
        return true;
      default:
        return false;
    }
  }

  @override
  void dispose() {
    albums.removeListener(changed);
    albums.dispose();
    tracks?.removeListener(changed);
    tracks?.dispose();
    super.dispose();
  }
}

/// Read-only information (About, Library Info, scan reports).
class InfoScreen extends WheelScreen {
  InfoScreen(super.title, this.loader) {
    unawaited(reload());
  }
  final Future<List<(String, String)>> Function() loader;
  List<(String, String)> lines = const [];
  int offset = 0;

  Future<void> reload() async {
    lines = await loader();
    changed();
  }

  @override
  bool handle(WheelInput input) {
    if (input is ScrollInput) {
      offset = (offset + input.steps.sign).clamp(0, (lines.length - 1).clamp(0, 1 << 20));
      changed();
      return true;
    }
    return input is SelectInput;
  }
}

class ClockScreen extends WheelScreen {
  ClockScreen() : super('Clock');
  @override
  bool handle(WheelInput input) => input is ScrollInput || input is SelectInput;
}

/// Wheel-driven text entry (search, playlist names). Hardware keyboards can
/// type directly.
class TextEntryScreen extends WheelScreen {
  TextEntryScreen({
    required String title,
    required this.onDone,
    this.initial = '',
    this.onChanged,
    this.doneLabel = 'Done',
  })  : text = initial,
        super(title);

  final FutureOr<void> Function(String text) onDone;
  final void Function(String text)? onChanged;
  final String initial;
  final String doneLabel;
  String text;
  int cursor = 0;

  static const String space = '␣';
  static const String delete = '⌫';
  static const String done = '✓';
  static final List<String> characters = [
    done,
    ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''),
    ...'0123456789'.split(''),
    space,
    delete,
    ...'.,\'-&!?'.split(''),
  ];

  String get currentChar => characters[cursor];

  /// Optional live status line (e.g. "12 results").
  String? status;

  void _changed() {
    onChanged?.call(text);
    changed();
  }

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case ScrollInput(:final steps):
        cursor = (cursor + steps) % characters.length;
        changed();
        return true;
      case SelectInput() || TapRowInput():
        final c = currentChar;
        if (c == done) {
          unawaited(Future.sync(() => onDone(text.trim())));
        } else if (c == delete) {
          if (text.isNotEmpty) text = text.substring(0, text.length - 1);
          _changed();
        } else {
          text += c == space ? ' ' : c;
          _changed();
        }
        return true;
      case CharacterInput(:final character):
        if (character == '\n') {
          unawaited(Future.sync(() => onDone(text.trim())));
        } else {
          text += character;
          _changed();
        }
        return true;
      case BackspaceInput():
        if (text.isNotEmpty) {
          text = text.substring(0, text.length - 1);
          _changed();
        }
        return true;
      default:
        return false;
    }
  }
}

/// A single numeric value adjusted with the wheel.
class SliderScreen extends WheelScreen {
  SliderScreen({
    required String title,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.format,
    required this.onChanged,
  }) : super(title);

  double value;
  final double min;
  final double max;
  final double step;
  final String Function(double v) format;
  final void Function(double v) onChanged;

  double get fraction => max == min ? 0 : ((value - min) / (max - min)).clamp(0.0, 1.0);

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case ScrollInput(:final steps):
        final next = (value + steps.sign * step).clamp(min, max);
        if (next != value) {
          value = next;
          onChanged(value);
          changed();
        }
        return true;
      case SelectInput():
        pop?.call();
        return true;
      default:
        return false;
    }
  }
}
