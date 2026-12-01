import '../../database/sql_executor.dart';
import '../models/library_models.dart';
import '../queries.dart';

/// Manual and smart playlists. Independent of themes and of scanning.
class PlaylistRepository {
  PlaylistRepository(this._db, {int Function()? clock})
      : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SqlExecutor _db;
  final int Function() _now;

  Future<List<Playlist>> all() async {
    final r = await _db.select('''
      SELECT p.id, p.name, p.kind, p.smart_rules,
        (SELECT COUNT(*) FROM playlist_tracks pt JOIN tracks t ON t.id = pt.track_id
          WHERE pt.playlist_id = p.id AND t.hidden = 0) AS n
      FROM playlists p ORDER BY p.sort_order, p.name COLLATE NOCASE''');
    return [
      for (final row in r.iter)
        Playlist(
          id: row.int_('id'),
          name: row.str('name'),
          kind: row.str('kind') == 'smart' ? PlaylistKind.smart : PlaylistKind.manual,
          smartRules: row.strOrNull('smart_rules'),
          trackCount: row.int_('n'),
        ),
    ];
  }

  Future<Playlist?> byId(int id) async {
    final list = await all();
    for (final p in list) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// The query that lists a playlist's tracks, manual or smart.
  TrackListQuery queryFor(Playlist p) => p.kind == PlaylistKind.smart
      ? SmartPlaylistQuery(p.id, SmartRules.fromJson(p.smartRules ?? '{}'))
      : PlaylistTracksQuery(p.id);

  Future<int> create(String name) async {
    final now = _now();
    final r = await _db.execute(
      'INSERT INTO playlists (name, kind, sort_order, created_at, updated_at) '
      "VALUES (?, 'manual', (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM playlists), ?, ?)",
      [_validName(name), now, now],
    );
    return r.lastId;
  }

  Future<int> createSmart(String name, SmartRules rules) async {
    final problem = rules.validate();
    if (problem != null) throw ArgumentError(problem);
    final now = _now();
    final r = await _db.execute(
      'INSERT INTO playlists (name, kind, smart_rules, sort_order, created_at, updated_at) '
      "VALUES (?, 'smart', ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM playlists), ?, ?)",
      [_validName(name), rules.toJson(), now, now],
    );
    return r.lastId;
  }

  Future<void> updateSmartRules(int playlistId, SmartRules rules) async {
    final problem = rules.validate();
    if (problem != null) throw ArgumentError(problem);
    await _db.execute(
      "UPDATE playlists SET smart_rules = ?, updated_at = ? WHERE id = ? AND kind = 'smart'",
      [rules.toJson(), _now(), playlistId],
    );
  }

  Future<void> rename(int playlistId, String name) => _db.execute(
        'UPDATE playlists SET name = ?, updated_at = ? WHERE id = ?',
        [_validName(name), _now(), playlistId],
      );

  Future<void> delete(int playlistId) =>
      _db.execute('DELETE FROM playlists WHERE id = ?', [playlistId]);

  /// Appends [trackIds] (duplicates allowed, like classic players).
  Future<void> addTracks(int playlistId, List<int> trackIds) async {
    if (trackIds.isEmpty) return;
    final now = _now();
    final base = await _nextPosition(playlistId);
    await _db.batch([
      for (var i = 0; i < trackIds.length; i++)
        SqlCommand(
          'INSERT INTO playlist_tracks (playlist_id, track_id, position, added_at) VALUES (?, ?, ?, ?)',
          [playlistId, trackIds[i], base + i, now],
        ),
      SqlCommand('UPDATE playlists SET updated_at = ? WHERE id = ?', [now, playlistId]),
    ]);
  }

  Future<int> _nextPosition(int playlistId) async {
    final r = await _db.select(
      'SELECT COALESCE(MAX(position) + 1, 0) AS p FROM playlist_tracks WHERE playlist_id = ?',
      [playlistId],
    );
    return r[0].int_('p');
  }

  /// Entry ids in order (an entry is one occurrence of a track).
  Future<List<int>> entryIds(int playlistId) async {
    final r = await _db.select(
      'SELECT id FROM playlist_tracks WHERE playlist_id = ? ORDER BY position',
      [playlistId],
    );
    return [for (final row in r.rows) (row[0] as num).toInt()];
  }

  /// Removes the entry at [index] (in playlist order) and closes the gap.
  Future<void> removeAt(int playlistId, int index) async {
    final entries = await entryIds(playlistId);
    if (index < 0 || index >= entries.length) return;
    entries.removeAt(index);
    await _db.batch([
      SqlCommand('DELETE FROM playlist_tracks WHERE playlist_id = ? AND id NOT IN (${entries.isEmpty ? 'NULL' : entries.join(',')})', [playlistId]),
      ..._renumber(entries),
      SqlCommand('UPDATE playlists SET updated_at = ? WHERE id = ?', [_now(), playlistId]),
    ]);
  }

  /// Moves the entry at [from] to [to] (both in playlist order).
  Future<void> move(int playlistId, int from, int to) async {
    final entries = await entryIds(playlistId);
    if (from < 0 || from >= entries.length || to < 0 || to >= entries.length || from == to) {
      return;
    }
    final entry = entries.removeAt(from);
    entries.insert(to, entry);
    await _db.batch([
      ..._renumber(entries),
      SqlCommand('UPDATE playlists SET updated_at = ? WHERE id = ?', [_now(), playlistId]),
    ]);
  }

  List<SqlCommand> _renumber(List<int> entries) => [
        for (var i = 0; i < entries.length; i++)
          SqlCommand('UPDATE playlist_tracks SET position = ? WHERE id = ?', [i, entries[i]]),
      ];

  static String _validName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError('Playlist name cannot be empty');
    return trimmed.length > 120 ? trimmed.substring(0, 120) : trimmed;
  }
}
