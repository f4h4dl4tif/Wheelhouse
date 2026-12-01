import '../../database/sql_executor.dart';

/// Ratings, favourites, play counts and listening history.
///
/// All of it stays in the local database: listening history is never
/// uploaded anywhere.
class UserDataRepository {
  UserDataRepository(this._db, {int Function()? clock})
      : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SqlExecutor _db;
  final int Function() _now;

  /// Sets a 1–5 star rating; 0 clears it.
  Future<void> setRating(int trackId, int rating) async {
    if (rating < 0 || rating > 5) throw RangeError.range(rating, 0, 5, 'rating');
    if (rating == 0) {
      await _db.execute('DELETE FROM ratings WHERE track_id = ?', [trackId]);
    } else {
      await _db.execute(
        'INSERT INTO ratings (track_id, rating, updated_at) VALUES (?, ?, ?) '
        'ON CONFLICT(track_id) DO UPDATE SET rating = excluded.rating, updated_at = excluded.updated_at',
        [trackId, rating, _now()],
      );
    }
  }

  Future<int> rating(int trackId) async {
    final r = await _db.select('SELECT rating FROM ratings WHERE track_id = ?', [trackId]);
    return r.isEmpty ? 0 : r[0].int_('rating');
  }

  Future<bool> isFavorite(int trackId) async {
    final r = await _db.select('SELECT 1 FROM favorites WHERE track_id = ?', [trackId]);
    return !r.isEmpty;
  }

  Future<void> setFavorite(int trackId, bool favorite) async {
    if (favorite) {
      await _db.execute(
        'INSERT OR IGNORE INTO favorites (track_id, added_at) VALUES (?, ?)',
        [trackId, _now()],
      );
    } else {
      await _db.execute('DELETE FROM favorites WHERE track_id = ?', [trackId]);
    }
  }

  /// Returns the new favourite state.
  Future<bool> toggleFavorite(int trackId) async {
    final next = !await isFavorite(trackId);
    await setFavorite(trackId, next);
    return next;
  }

  /// Records a qualifying listen: bumps the play count and appends history.
  Future<void> recordPlay(int trackId, {required int listenedMs, required bool completed}) async {
    final now = _now();
    await _db.batch([
      SqlCommand(
        'UPDATE tracks SET play_count = play_count + 1, last_played = ? WHERE id = ?',
        [now, trackId],
      ),
      SqlCommand(
        'INSERT INTO playback_history (track_id, played_at, listened_ms, completed) VALUES (?, ?, ?, ?)',
        [trackId, now, listenedMs, if (completed) 1 else 0],
      ),
    ]);
  }

  Future<void> recordSkip(int trackId) =>
      _db.execute('UPDATE tracks SET skip_count = skip_count + 1 WHERE id = ?', [trackId]);

  Future<int> historyCount() async {
    final r = await _db.select('SELECT COUNT(*) AS n FROM playback_history');
    return r[0].int_('n');
  }

  /// Clears listening history and play statistics (Settings > Reset).
  Future<void> clearHistory() => _db.batch(const [
        SqlCommand('DELETE FROM playback_history'),
        SqlCommand('UPDATE tracks SET play_count = 0, skip_count = 0, last_played = NULL'),
      ]);
}
