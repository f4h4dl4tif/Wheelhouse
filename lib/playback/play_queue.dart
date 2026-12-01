import 'dart:math';

import '../data/models/app_settings.dart';

/// One occurrence of a track in the queue. The same track may appear more
/// than once (e.g. added twice via Play Next), so entries carry a unique key.
class QueueEntry {
  QueueEntry(this.trackId, this.key);
  final int trackId;
  final int key;
  @override
  String toString() => 'QueueEntry($trackId#$key)';
}

/// The play queue: a linear (source) order and an optional shuffled order
/// over the same entries, plus a cursor. Pure logic with no I/O, so it is
/// exhaustively unit-testable and independent of any audio engine or theme.
class PlayQueue {
  PlayQueue({Random? random}) : _random = random ?? Random();

  final Random _random;
  List<QueueEntry> _linear = [];
  List<QueueEntry>? _shuffled;
  int _pos = 0;
  int _nextKey = 0;

  bool get isShuffled => _shuffled != null;
  bool get isEmpty => _linear.isEmpty;
  int get length => _linear.length;
  List<QueueEntry> get _order => _shuffled ?? _linear;

  /// Index of the current entry in play order.
  int get position => _pos;

  QueueEntry? get current => _linear.isEmpty ? null : _order[_pos];
  int? get currentId => current?.trackId;

  /// Track ids in play order (for "Up Next" style displays).
  List<int> get playOrderIds => [for (final e in _order) e.trackId];

  QueueEntry _entry(int id) => QueueEntry(id, _nextKey++);

  /// Loads [trackIds]. With [shuffle] and no [startIndex] (a "Shuffle"
  /// command rather than a chosen song), the first song is random too.
  void load(List<int> trackIds, {int? startIndex, bool shuffle = false}) {
    _linear = [for (final id in trackIds) _entry(id)];
    _shuffled = null;
    final start = startIndex ?? (shuffle && trackIds.isNotEmpty ? _random.nextInt(trackIds.length) : 0);
    _pos = trackIds.isEmpty ? 0 : start.clamp(0, trackIds.length - 1);
    if (shuffle && _linear.isNotEmpty) _shuffleAround(_linear[_pos]);
  }

  void clear() => load(const []);

  void setShuffle(bool on) {
    if (on == isShuffled || _linear.isEmpty) {
      if (!on) _shuffled = null;
      return;
    }
    final cur = current!;
    if (on) {
      _shuffleAround(cur);
    } else {
      _shuffled = null;
      _pos = _linear.indexOf(cur);
    }
  }

  /// Current entry first, then the rest in random order.
  void _shuffleAround(QueueEntry cur) {
    final rest = [for (final e in _linear) if (!identical(e, cur)) e]..shuffle(_random);
    _shuffled = [cur, ...rest];
    _pos = 0;
  }

  bool hasNext(RepeatMode repeat) =>
      _linear.isNotEmpty && (repeat == RepeatMode.all || _pos < _order.length - 1);

  bool hasPrevious(RepeatMode repeat) =>
      _linear.isNotEmpty && (repeat == RepeatMode.all || _pos > 0);

  /// Moves to the next entry. Repeat-one is handled by the engine (it loops
  /// the current item), so here it behaves like repeat-off for explicit
  /// skips. Returns the new current id, or null at the end of the queue.
  int? advance(RepeatMode repeat) {
    if (_linear.isEmpty) return null;
    if (_pos < _order.length - 1) {
      _pos++;
    } else if (repeat == RepeatMode.all) {
      _pos = 0;
    } else {
      return null;
    }
    return currentId;
  }

  int? previous(RepeatMode repeat) {
    if (_linear.isEmpty) return null;
    if (_pos > 0) {
      _pos--;
    } else if (repeat == RepeatMode.all) {
      _pos = _order.length - 1;
    } else {
      return null;
    }
    return currentId;
  }

  /// Up to [count] entries after the current one, wrapping for repeat-all.
  List<QueueEntry> upcoming(int count, RepeatMode repeat) {
    final order = _order;
    final out = <QueueEntry>[];
    for (var i = 1; i <= count; i++) {
      final idx = _pos + i;
      if (idx < order.length) {
        out.add(order[idx]);
      } else if (repeat == RepeatMode.all && order.length > 1) {
        final wrapped = idx % order.length;
        if (wrapped == _pos) break;
        out.add(order[wrapped]);
      } else {
        break;
      }
    }
    return out;
  }

  void jumpTo(int playIndex) {
    if (playIndex < 0 || playIndex >= _order.length) throw RangeError.index(playIndex, _order);
    _pos = playIndex;
  }

  /// Inserts [trackIds] right after the current entry (in both orders).
  void playNext(List<int> trackIds) {
    if (trackIds.isEmpty) return;
    if (_linear.isEmpty) {
      load(trackIds);
      return;
    }
    final entries = [for (final id in trackIds) _entry(id)];
    final cur = current!;
    _linear.insertAll(_linear.indexOf(cur) + 1, entries);
    _shuffled?.insertAll(_pos + 1, entries);
  }

  /// Appends [trackIds] to the end of the queue (in both orders).
  void append(List<int> trackIds) {
    if (trackIds.isEmpty) return;
    if (_linear.isEmpty) {
      load(trackIds);
      return;
    }
    final entries = [for (final id in trackIds) _entry(id)];
    _linear.addAll(entries);
    _shuffled?.addAll(entries);
  }

  /// Removes the entry at [playIndex]. Removing the current entry makes the
  /// following entry current.
  void removeAt(int playIndex) {
    final order = _order;
    if (playIndex < 0 || playIndex >= order.length) return;
    final victim = order[playIndex];
    _linear.remove(victim);
    _shuffled?.remove(victim);
    if (playIndex < _pos || (_pos >= _order.length && _pos > 0)) _pos--;
  }

  /// Removes every occurrence of [trackId] (e.g. the file became unplayable).
  void removeTrack(int trackId) {
    for (var i = _order.length - 1; i >= 0; i--) {
      if (_order[i].trackId == trackId) removeAt(i);
    }
  }

  // ---------------------------------------------------------- persistence

  Map<String, Object?> toJson() {
    final indexOf = {for (var i = 0; i < _linear.length; i++) _linear[i].key: i};
    return {
      'ids': [for (final e in _linear) e.trackId],
      'shuffle': _shuffled == null ? null : [for (final e in _shuffled!) indexOf[e.key]],
      'pos': _pos,
    };
  }

  void restore(Map<String, Object?> json) {
    final ids = [for (final v in (json['ids'] as List? ?? const [])) (v as num).toInt()];
    _linear = [for (final id in ids) _entry(id)];
    final shuffle = json['shuffle'] as List?;
    if (shuffle != null && shuffle.length == _linear.length) {
      _shuffled = [for (final i in shuffle) _linear[(i as num).toInt()]];
    } else {
      _shuffled = null;
    }
    final pos = (json['pos'] as num?)?.toInt() ?? 0;
    _pos = _linear.isEmpty ? 0 : pos.clamp(0, _linear.length - 1);
  }
}
