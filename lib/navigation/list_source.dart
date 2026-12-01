import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/logging.dart';

enum RowTrailing { none, chevron, value, check, nowPlaying, toggleOn, toggleOff }

/// One row in a menu list, independent of how a theme draws it.
class MenuRow {
  const MenuRow(
    this.label, {
    this.detail,
    this.trailing = RowTrailing.none,
    this.value,
    this.artworkKey,
    this.sortLetter,
    this.enabled = true,
    this.payload,
    this.semanticHint,
  });

  final String label;

  /// Secondary line (artist under song title in two-line themes).
  final String? detail;
  final RowTrailing trailing;

  /// Right-aligned value text for settings rows ("On", "256 MB").
  final String? value;
  final String? artworkKey;

  /// Letter shown in the fast-scroll overlay.
  final String? sortLetter;
  final bool enabled;
  final Object? payload;
  final String? semanticHint;
}

/// A (possibly huge) list of rows that loads lazily.
abstract class ListSource extends ChangeNotifier {
  int get count;
  bool get ready;

  /// Returns the row if loaded; otherwise schedules a load and returns null.
  MenuRow? rowAt(int index);

  /// Optional: index of the first row whose sort key starts at [letter].
  Future<int?> indexForLetter(String letter) async => null;

  Future<void> refresh();
}

class StaticListSource extends ListSource {
  StaticListSource(this.rows);
  List<MenuRow> rows;

  void replace(List<MenuRow> next) {
    rows = next;
    notifyListeners();
  }

  @override
  int get count => rows.length;
  @override
  bool get ready => true;
  @override
  MenuRow? rowAt(int index) => index >= 0 && index < rows.length ? rows[index] : null;
  @override
  Future<int?> indexForLetter(String letter) async {
    final l = letter.toLowerCase();
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].label.toLowerCase().startsWith(l)) return i;
    }
    return null;
  }

  @override
  Future<void> refresh() async => notifyListeners();
}

/// Rows built from asynchronously computed content (e.g. a settings page
/// whose values come from the database).
class AsyncListSource extends ListSource {
  AsyncListSource(this.builder) {
    unawaited(refresh());
  }
  final Future<List<MenuRow>> Function() builder;
  List<MenuRow> _rows = const [];
  bool _ready = false;

  @override
  int get count => _rows.length;
  @override
  bool get ready => _ready;
  @override
  MenuRow? rowAt(int index) => index >= 0 && index < _rows.length ? _rows[index] : null;

  @override
  Future<void> refresh() async {
    try {
      _rows = await builder();
    } catch (e, s) {
      AppLog.get('ui').warning('Menu build failed', e, s);
      _rows = const [MenuRow('Unavailable', enabled: false)];
    }
    _ready = true;
    notifyListeners();
  }
}

/// Windowed loader over a paged repository query. Keeps at most
/// [maxPages] pages in memory so 100k-row lists stay cheap.
class PagedListSource<T> extends ListSource {
  PagedListSource({
    required this.counter,
    required this.loader,
    required this.toRow,
    this.letterIndex,
    this.pageSize = 80,
    this.maxPages = 12,
  }) {
    unawaited(refresh());
  }

  final Future<int> Function() counter;
  final Future<List<T>> Function(int offset, int limit) loader;
  final MenuRow Function(T item, int index) toRow;
  final Future<int?> Function(String letter)? letterIndex;
  final int pageSize;
  final int maxPages;

  int? _count;
  final Map<int, List<T>> _pages = {};
  final Set<int> _loading = {};
  int _generation = 0;
  bool _disposed = false;

  @override
  int get count => _count ?? 0;
  @override
  bool get ready => _count != null;

  T? itemAt(int index) {
    final page = _pages[index ~/ pageSize];
    final offset = index % pageSize;
    if (page == null || offset >= page.length) {
      _ensure(index ~/ pageSize);
      return null;
    }
    return page[offset];
  }

  /// Loads (if necessary) and returns the item at [index].
  Future<T?> fetch(int index) async {
    final cached = itemAt(index);
    if (cached != null) return cached;
    final items = await loader(index, 1);
    return items.isEmpty ? null : items.first;
  }

  @override
  MenuRow? rowAt(int index) {
    final item = itemAt(index);
    return item == null ? null : toRow(item, index);
  }

  void _ensure(int page) {
    if (_pages.containsKey(page) || _loading.contains(page) || _count == null) return;
    if (page * pageSize >= _count!) return;
    _loading.add(page);
    final generation = _generation;
    loader(page * pageSize, pageSize).then((items) {
      if (_disposed || generation != _generation) return;
      _pages[page] = items;
      while (_pages.length > maxPages) {
        // Evict the page furthest from the one just loaded.
        final far = _pages.keys.reduce((a, b) => (a - page).abs() > (b - page).abs() ? a : b);
        _pages.remove(far);
      }
      notifyListeners();
    }).catchError((Object e) {
      AppLog.get('ui').warning('Page $page failed to load', e);
    }).whenComplete(() => _loading.remove(page));
  }

  /// Warms pages around [index] (called as the selection moves).
  void prefetchAround(int index) {
    final page = index ~/ pageSize;
    _ensure(page);
    if (index % pageSize > pageSize * 0.7) _ensure(page + 1);
    if (index % pageSize < pageSize * 0.3 && page > 0) _ensure(page - 1);
  }

  @override
  Future<int?> indexForLetter(String letter) async => letterIndex?.call(letter);

  @override
  Future<void> refresh() async {
    _generation++;
    try {
      final n = await counter();
      if (_disposed) return;
      _count = n;
      _pages.clear();
      _loading.clear();
      notifyListeners();
    } catch (e) {
      AppLog.get('ui').warning('List count failed', e);
      _count = 0;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Fixed rows followed by a paged source (e.g. "All Albums" + albums).
class CompositeListSource extends ListSource {
  CompositeListSource(this.prefix, this.body) {
    body.addListener(notifyListeners);
  }
  final List<MenuRow> prefix;
  final ListSource body;

  @override
  int get count => prefix.length + body.count;
  @override
  bool get ready => body.ready;
  @override
  MenuRow? rowAt(int index) =>
      index < prefix.length ? prefix[index] : body.rowAt(index - prefix.length);

  @override
  Future<int?> indexForLetter(String letter) async {
    final i = await body.indexForLetter(letter);
    return i == null ? null : i + prefix.length;
  }

  @override
  Future<void> refresh() => body.refresh();

  @override
  void dispose() {
    body.removeListener(notifyListeners);
    body.dispose();
    super.dispose();
  }
}
