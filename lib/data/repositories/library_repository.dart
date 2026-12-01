import '../../database/sql_executor.dart';
import '../library_maintenance.dart';
import '../models/library_models.dart';
import '../queries.dart';

/// Read access to the indexed library, designed for paged browsing of very
/// large collections (all list queries are index-backed and windowed).
class LibraryRepository {
  LibraryRepository(this._db);

  final SqlExecutor _db;

  ArtistGrouping grouping = ArtistGrouping.albumArtist;

  // ------------------------------------------------------------ track lists

  static const _joinAliases = {
    'ar.': 'JOIN artists ar ON ar.id = t.artist_id',
    'al.': 'JOIN albums al ON al.id = t.album_id',
    'aa.': 'JOIN artists aa ON aa.id = t.album_artist_id',
    'g.': 'LEFT JOIN genres g ON g.id = t.genre_id',
    'c.': 'LEFT JOIN composers c ON c.id = t.composer_id',
    'r.': 'LEFT JOIN ratings r ON r.track_id = t.id',
    'f.': 'LEFT JOIN favorites f ON f.track_id = t.id',
  };

  /// Only the joins a WHERE/ORDER fragment references (keeps COUNT and id
  /// queries cheap on big libraries).
  static String _minimalJoins(String sql) {
    final buffer = StringBuffer();
    _joinAliases.forEach((alias, join) {
      if (RegExp('(^|[^a-z_])${RegExp.escape(alias)}').hasMatch(sql)) {
        buffer.writeln(join);
      }
    });
    return buffer.toString();
  }

  Future<int> count(TrackListQuery query) async {
    final q = query.compile(grouping);
    final r = await _db.select(
      'SELECT COUNT(*) AS n FROM tracks t ${q.extraJoin} ${_minimalJoins(q.where)} WHERE ${q.where}',
      q.args,
    );
    final n = r[0].int_('n');
    return q.limit == null ? n : (n < q.limit! ? n : q.limit!);
  }

  Future<List<Track>> page(TrackListQuery query, int offset, int limit) async {
    final q = query.compile(grouping);
    var take = limit;
    if (q.limit != null) {
      if (offset >= q.limit!) return const [];
      take = (q.limit! - offset).clamp(0, limit);
    }
    final r = await _db.select(
      'SELECT ${Track.selectColumns} FROM tracks t ${q.extraJoin} ${Track.trackJoins} '
      'WHERE ${q.where} ORDER BY ${q.orderBy} LIMIT ? OFFSET ?',
      [...q.args, take, offset],
    );
    return [for (final row in r.iter) Track.fromRow(row)];
  }

  /// All ids in list order — used to build a play queue from any list.
  Future<List<int>> ids(TrackListQuery query) async {
    final q = query.compile(grouping);
    final r = await _db.select(
      'SELECT t.id FROM tracks t ${q.extraJoin} '
      '${_minimalJoins('${q.where} ${q.orderBy}')} '
      'WHERE ${q.where} ORDER BY ${q.orderBy}${q.limit == null ? '' : ' LIMIT ${q.limit}'}',
      q.args,
    );
    return [for (final row in r.rows) (row[0] as num).toInt()];
  }

  Future<Track?> track(int id) async {
    final r = await _db.select(
      'SELECT ${Track.selectColumns} FROM tracks t ${Track.trackJoins} WHERE t.id = ?',
      [id],
    );
    return r.isEmpty ? null : Track.fromRow(r[0]);
  }

  /// Tracks for [ids], returned in the same order (missing ids skipped).
  Future<List<Track>> tracksByIds(List<int> ids) async {
    if (ids.isEmpty) return const [];
    final byId = <int, Track>{};
    // SQLite's default variable limit is 32766; chunk well below it.
    for (var i = 0; i < ids.length; i += 500) {
      final chunk = ids.sublist(i, (i + 500).clamp(0, ids.length));
      final marks = List.filled(chunk.length, '?').join(',');
      final r = await _db.select(
        'SELECT ${Track.selectColumns} FROM tracks t ${Track.trackJoins} WHERE t.id IN ($marks)',
        chunk,
      );
      for (final row in r.iter) {
        final t = Track.fromRow(row);
        byId[t.id] = t;
      }
    }
    return [for (final id in ids) ?byId[id]];
  }

  Future<int> randomTrackCount() => count(const AllSongsQuery());

  /// A shuffled list of all visible track ids (Shuffle Songs).
  Future<List<int>> shuffledIds() async {
    final r = await _db.select('SELECT id FROM tracks WHERE hidden = 0 ORDER BY random()');
    return [for (final row in r.rows) (row[0] as num).toInt()];
  }

  // -------------------------------------------------------- entity browsing

  String get _artistCountColumn => grouping == ArtistGrouping.albumArtist
      ? 'album_artist_track_count'
      : 'track_count';

  Future<int> artistCount() async {
    final r = await _db.select('SELECT COUNT(*) AS n FROM artists WHERE $_artistCountColumn > 0');
    return r[0].int_('n');
  }

  Future<List<NamedEntry>> artists(int offset, int limit) async {
    final r = await _db.select(
      'SELECT id, name, $_artistCountColumn AS n FROM artists '
      'WHERE $_artistCountColumn > 0 ORDER BY sort_name LIMIT ? OFFSET ?',
      [limit, offset],
    );
    return [
      for (final row in r.iter)
        NamedEntry(id: row.int_('id'), name: row.str('name'), count: row.int_('n')),
    ];
  }

  Future<int> albumCount({int? artistId}) async {
    if (artistId == null) {
      final r = await _db.select('SELECT COUNT(*) AS n FROM albums WHERE track_count > 0');
      return r[0].int_('n');
    }
    final r = await _db.select(
      'SELECT COUNT(DISTINCT album_id) AS n FROM tracks WHERE hidden = 0 AND ${_artistColumn()} = ?',
      [artistId],
    );
    return r[0].int_('n');
  }

  String _artistColumn() =>
      grouping == ArtistGrouping.albumArtist ? 'album_artist_id' : 'artist_id';

  Future<List<AlbumEntry>> albums(int offset, int limit, {int? artistId}) async {
    final QueryResult r;
    if (artistId == null) {
      r = await _db.select(
        'SELECT ${AlbumEntry.selectColumns} FROM albums al '
        'JOIN artists ar ON ar.id = al.album_artist_id '
        'WHERE al.track_count > 0 ORDER BY al.sort_title, ar.sort_name LIMIT ? OFFSET ?',
        [limit, offset],
      );
    } else {
      r = await _db.select(
        'SELECT ${AlbumEntry.selectColumns} FROM albums al '
        'JOIN artists ar ON ar.id = al.album_artist_id '
        'WHERE al.id IN (SELECT DISTINCT album_id FROM tracks WHERE hidden = 0 AND ${_artistColumn()} = ?) '
        'ORDER BY al.year IS NULL, al.year, al.sort_title LIMIT ? OFFSET ?',
        [artistId, limit, offset],
      );
    }
    return [for (final row in r.iter) AlbumEntry.fromRow(row)];
  }

  Future<AlbumEntry?> album(int id) async {
    final r = await _db.select(
      'SELECT ${AlbumEntry.selectColumns} FROM albums al '
      'JOIN artists ar ON ar.id = al.album_artist_id WHERE al.id = ?',
      [id],
    );
    return r.isEmpty ? null : AlbumEntry.fromRow(r[0]);
  }

  Future<int> genreCount() => _namedCount('genres');
  Future<List<NamedEntry>> genres(int offset, int limit) => _named('genres', offset, limit);
  Future<int> composerCount() => _namedCount('composers');
  Future<List<NamedEntry>> composers(int offset, int limit) =>
      _named('composers', offset, limit);

  Future<int> _namedCount(String table) async {
    final r = await _db.select('SELECT COUNT(*) AS n FROM $table WHERE track_count > 0');
    return r[0].int_('n');
  }

  Future<List<NamedEntry>> _named(String table, int offset, int limit) async {
    final r = await _db.select(
      'SELECT id, name, track_count FROM $table WHERE track_count > 0 '
      'ORDER BY sort_name LIMIT ? OFFSET ?',
      [limit, offset],
    );
    return [
      for (final row in r.iter)
        NamedEntry(id: row.int_('id'), name: row.str('name'), count: row.int_('track_count')),
    ];
  }

  /// Artwork hashes for the split-screen slideshow (random albums with art).
  Future<List<String>> randomArtworkHashes(int limit) async {
    final r = await _db.select(
      'SELECT artwork_hash FROM albums WHERE artwork_hash IS NOT NULL AND track_count > 0 '
      'ORDER BY random() LIMIT ?',
      [limit],
    );
    return [for (final row in r.rows) row[0] as String];
  }

  /// A track carrying [hash], used to re-extract evicted artwork.
  Future<Track?> trackWithArtwork(String hash) async {
    final r = await _db.select(
      'SELECT ${Track.selectColumns} FROM tracks t ${Track.trackJoins} '
      'WHERE t.artwork_hash = ? AND t.is_available = 1 LIMIT 1',
      [hash],
    );
    return r.isEmpty ? null : Track.fromRow(r[0]);
  }

  // ------------------------------------------------------------- statistics

  Future<LibraryStats> stats() async {
    final r = await _db.select('''
      SELECT
        (SELECT COUNT(*) FROM tracks WHERE hidden = 0) AS songs,
        (SELECT COUNT(*) FROM albums WHERE track_count > 0) AS albums,
        (SELECT COUNT(*) FROM artists WHERE album_artist_track_count > 0 OR track_count > 0) AS artists,
        (SELECT COALESCE(SUM(duration_ms), 0) FROM tracks WHERE hidden = 0) AS duration,
        (SELECT COALESCE(SUM(file_size), 0) FROM tracks WHERE hidden = 0) AS bytes,
        (SELECT COUNT(*) FROM tracks WHERE is_available = 0) AS unavailable,
        (SELECT COUNT(*) FROM tracks WHERE duplicate_of IS NOT NULL) AS duplicates''');
    final row = r[0];
    return LibraryStats(
      songs: row.int_('songs'),
      albums: row.int_('albums'),
      artists: row.int_('artists'),
      totalDuration: Duration(milliseconds: row.int_('duration')),
      totalBytes: row.int_('bytes'),
      unavailable: row.int_('unavailable'),
      duplicates: row.int_('duplicates'),
    );
  }

  /// Format breakdown for the Library Info screen.
  Future<Map<String, int>> formatCounts() async {
    final r = await _db.select(
      "SELECT COALESCE(codec, format, '?') AS f, COUNT(*) AS n FROM tracks "
      'WHERE hidden = 0 GROUP BY f ORDER BY n DESC',
    );
    return {for (final row in r.iter) row.str('f'): row.int_('n')};
  }

  Future<List<Track>> unavailableTracks({int limit = 200}) async {
    final r = await _db.select(
      'SELECT ${Track.selectColumns} FROM tracks t ${Track.trackJoins} '
      'WHERE t.is_available = 0 ORDER BY t.title_sort LIMIT ?',
      [limit],
    );
    return [for (final row in r.iter) Track.fromRow(row)];
  }

  /// Marks a track unplayable (e.g. the decoder rejected it at playback).
  Future<void> markUnavailable(int trackId, String reason, {required bool hideDuplicates}) async {
    await _db.execute(
      'UPDATE tracks SET is_available = 0, unavailable_reason = ?, hidden = 1 WHERE id = ?',
      [reason, trackId],
    );
  }

  Future<void> refreshDerived({required bool hideDuplicates}) =>
      _db.batch(refreshDerivedState(hideDuplicates: hideDuplicates));

  /// Permanently removes rows for files that are gone (not merely offline).
  Future<int> purgeMissing() async {
    final r = await _db.execute(
      "DELETE FROM tracks WHERE is_available = 0 AND unavailable_reason = 'missing'",
    );
    await _db.execute(
      'DELETE FROM tracks_fts WHERE rowid NOT IN (SELECT id FROM tracks)',
    );
    await _db.batch(refreshAggregates);
    return r.changes;
  }
}

class LibraryStats {
  const LibraryStats({
    required this.songs,
    required this.albums,
    required this.artists,
    required this.totalDuration,
    required this.totalBytes,
    required this.unavailable,
    required this.duplicates,
  });
  final int songs;
  final int albums;
  final int artists;
  final Duration totalDuration;
  final int totalBytes;
  final int unavailable;
  final int duplicates;
}
