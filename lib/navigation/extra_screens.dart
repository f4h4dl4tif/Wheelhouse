import 'dart:async';

import 'list_source.dart';
import 'screens.dart';
import 'wheel_input.dart';

/// Select starts/stops; scrolling while running records a lap; holding
/// Select resets.
class StopwatchScreen extends WheelScreen {
  StopwatchScreen() : super('Stopwatch');

  final Stopwatch _sw = Stopwatch();
  final List<Duration> laps = [];
  Timer? _ticker;

  Duration get elapsed => _sw.elapsed;
  bool get running => _sw.isRunning;

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case SelectInput() || TapRowInput():
        if (_sw.isRunning) {
          _sw.stop();
          _ticker?.cancel();
        } else {
          _sw.start();
          _ticker = Timer.periodic(const Duration(milliseconds: 47), (_) => changed());
        }
        changed();
        return true;
      case ScrollInput(:final steps):
        if (_sw.isRunning && steps > 0) {
          laps.insert(0, _sw.elapsed);
          if (laps.length > 20) laps.removeLast();
          changed();
        }
        return true;
      case SelectHoldInput():
        _sw
          ..stop()
          ..reset();
        _ticker?.cancel();
        laps.clear();
        changed();
        return true;
      default:
        return false;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

/// Lists a model's colours (its real colourways, then Liquid Glass);
/// highlighting one previews it live. Select applies, Menu goes back.
class ColourPickerScreen extends ListScreen {
  ColourPickerScreen({
    required super.source,
    required super.title,
    required this.onPreview,
    required this.onApply,
    required int currentIndex,
  }) : super(initialIndex: currentIndex);

  final void Function(int? variant) onPreview;
  final void Function(int variant) onApply;

  @override
  void onEnter() => onPreview(selected);

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case ScrollInput() || CharacterInput():
        final handled = super.handle(input);
        onPreview(selected);
        return handled;
      case SelectInput():
        onApply(selected);
        return true;
      case TapRowInput(:final index):
        if (index == selected) {
          onApply(selected);
        } else {
          select(index);
          onPreview(selected);
        }
        return true;
      case MenuInput():
        onPreview(null);
        return false; // let the navigator pop
      default:
        return super.handle(input);
    }
  }
}

/// Lists themes; highlighting one previews it live on the whole device.
/// Select applies, Menu cancels the preview.
class ThemePickerScreen extends ListScreen {
  ThemePickerScreen({
    required super.source,
    required this.themeIds,
    required this.onPreview,
    required this.onApply,
    required int currentIndex,
  }) : super(title: 'Theme', initialIndex: currentIndex);

  final List<String> themeIds;
  final void Function(String? id) onPreview;
  final void Function(String id) onApply;

  @override
  void onEnter() => onPreview(themeIds[selected]);

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case ScrollInput() || CharacterInput():
        final handled = super.handle(input);
        onPreview(themeIds[selected]);
        return handled;
      case SelectInput():
        onApply(themeIds[selected]);
        return true;
      case TapRowInput(:final index):
        if (index == selected) {
          onApply(themeIds[selected]);
        } else {
          select(index);
          onPreview(themeIds[selected]);
        }
        return true;
      case MenuInput():
        onPreview(null);
        return false; // let the navigator pop
      default:
        return super.handle(input);
    }
  }

  @override
  void onExit() => onPreview(null);
}

/// Reorders a manual playlist: Select picks up the highlighted song, the
/// wheel moves it, Select drops it.
class ReorderScreen extends ListScreen {
  ReorderScreen({
    required super.title,
    required StaticListSource super.source,
    required this.onMove,
  });

  final Future<void> Function(int from, int to) onMove;
  int? _movingFrom;

  bool get moving => _movingFrom != null;

  StaticListSource get _rows => source as StaticListSource;

  @override
  bool handle(WheelInput input) {
    switch (input) {
      case SelectInput() || TapRowInput():
        if (_movingFrom == null) {
          _movingFrom = selected;
          _mark(selected, true);
        } else {
          final from = _movingFrom!;
          _movingFrom = null;
          _mark(selected, false);
          if (from != selected) unawaited(onMove(from, selected));
        }
        changed();
        return true;
      case ScrollInput(:final steps):
        if (_movingFrom == null) return super.handle(input);
        final target = (selected + steps.sign).clamp(0, _rows.count - 1);
        if (target == selected) return true;
        final rows = List.of(_rows.rows);
        final row = rows.removeAt(selected);
        rows.insert(target, row);
        _rows.replace(rows);
        select(target);
        return true;
      case MenuInput():
        if (_movingFrom != null) {
          // Cancel the move: restore the original order.
          final rows = List.of(_rows.rows);
          final row = rows.removeAt(selected);
          rows.insert(_movingFrom!, row);
          _rows.replace(rows);
          select(_movingFrom!);
          _mark(selected, false);
          _movingFrom = null;
          return true;
        }
        return false;
      default:
        return super.handle(input);
    }
  }

  void _mark(int index, bool on) {
    final rows = List.of(_rows.rows);
    final r = rows[index];
    rows[index] = MenuRow(
      r.label,
      detail: r.detail,
      payload: r.payload,
      trailing: on ? RowTrailing.check : RowTrailing.none,
      value: on ? 'Moving' : null,
    );
    _rows.replace(rows);
  }
}
