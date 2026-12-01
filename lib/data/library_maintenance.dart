import '../database/sql_executor.dart';

/// SQL that recomputes derived library state: duplicate links, visibility,
/// per-entity counts, album artwork and orphan cleanup.
///
/// Shared by the scanner isolate (after a scan) and the app (when a setting
/// such as "Show duplicates" changes). Uses `UPDATE ... FROM` aggregates
/// rather than correlated subqueries so it stays fast at 100k+ tracks.
List<SqlCommand> refreshDerivedState({required bool hideDuplicates}) => [
      // Duplicate detection: identical content fingerprints among available
      // tracks; the oldest row is canonical.
      const SqlCommand('UPDATE tracks SET duplicate_of = NULL WHERE duplicate_of IS NOT NULL'),
      const SqlCommand('''
        UPDATE tracks SET duplicate_of = d.canonical
        FROM (
          SELECT quick_hash, MIN(id) AS canonical
          FROM tracks
          WHERE quick_hash IS NOT NULL AND is_available = 1
          GROUP BY quick_hash HAVING COUNT(*) > 1
        ) d
        WHERE tracks.quick_hash = d.quick_hash
          AND tracks.is_available = 1
          AND tracks.id <> d.canonical'''),
      SqlCommand('''
        UPDATE tracks SET hidden = CASE
            WHEN is_available = 0 THEN 1
            WHEN duplicate_of IS NOT NULL AND ? = 1 THEN 1
            ELSE 0 END
        WHERE hidden <> CASE
            WHEN is_available = 0 THEN 1
            WHEN duplicate_of IS NOT NULL AND ? = 1 THEN 1
            ELSE 0 END''', [if (hideDuplicates) 1 else 0, if (hideDuplicates) 1 else 0]),
      ...refreshAggregates,
    ];

const List<SqlCommand> refreshAggregates = [
  // Orphans first, so counts only touch live rows.
  SqlCommand('''
    DELETE FROM albums WHERE NOT EXISTS (SELECT 1 FROM tracks WHERE album_id = albums.id)'''),
  SqlCommand('''
    DELETE FROM artists
    WHERE NOT EXISTS (SELECT 1 FROM tracks WHERE artist_id = artists.id)
      AND NOT EXISTS (SELECT 1 FROM tracks WHERE album_artist_id = artists.id)
      AND NOT EXISTS (SELECT 1 FROM albums WHERE album_artist_id = artists.id)'''),
  SqlCommand('''
    DELETE FROM genres WHERE NOT EXISTS (SELECT 1 FROM tracks WHERE genre_id = genres.id)'''),
  SqlCommand('''
    DELETE FROM composers WHERE NOT EXISTS (SELECT 1 FROM tracks WHERE composer_id = composers.id)'''),

  SqlCommand('UPDATE artists SET track_count = 0, album_artist_track_count = 0, album_count = 0'),
  SqlCommand('''
    UPDATE artists SET track_count = s.c
    FROM (SELECT artist_id, COUNT(*) AS c FROM tracks WHERE hidden = 0 GROUP BY artist_id) s
    WHERE s.artist_id = artists.id'''),
  SqlCommand('''
    UPDATE artists SET album_artist_track_count = s.c, album_count = s.a
    FROM (
      SELECT album_artist_id, COUNT(*) AS c, COUNT(DISTINCT album_id) AS a
      FROM tracks WHERE hidden = 0 GROUP BY album_artist_id
    ) s
    WHERE s.album_artist_id = artists.id'''),

  SqlCommand('UPDATE albums SET track_count = 0, duration_ms = 0'),
  SqlCommand('''
    UPDATE albums SET track_count = s.c, duration_ms = s.d, year = COALESCE(s.y, albums.year)
    FROM (
      SELECT album_id, COUNT(*) AS c, SUM(duration_ms) AS d, MAX(year) AS y
      FROM tracks WHERE hidden = 0 GROUP BY album_id
    ) s
    WHERE s.album_id = albums.id'''),
  SqlCommand('''
    UPDATE albums SET artwork_hash = (
      SELECT t.artwork_hash FROM tracks t
      WHERE t.album_id = albums.id AND t.artwork_hash IS NOT NULL
      ORDER BY t.hidden, t.disc_no, t.track_no LIMIT 1)
    WHERE artwork_hash IS NULL
       OR NOT EXISTS (SELECT 1 FROM tracks t WHERE t.album_id = albums.id
                      AND t.artwork_hash = albums.artwork_hash)'''),

  SqlCommand('UPDATE genres SET track_count = 0'),
  SqlCommand('''
    UPDATE genres SET track_count = s.c
    FROM (SELECT genre_id, COUNT(*) AS c FROM tracks WHERE hidden = 0 AND genre_id IS NOT NULL GROUP BY genre_id) s
    WHERE s.genre_id = genres.id'''),
  SqlCommand('UPDATE composers SET track_count = 0'),
  SqlCommand('''
    UPDATE composers SET track_count = s.c
    FROM (SELECT composer_id, COUNT(*) AS c FROM tracks WHERE hidden = 0 AND composer_id IS NOT NULL GROUP BY composer_id) s
    WHERE s.composer_id = composers.id'''),
  SqlCommand('UPDATE folders SET track_count = 0'),
  SqlCommand('''
    UPDATE folders SET track_count = s.c
    FROM (SELECT folder_id, COUNT(*) AS c FROM tracks WHERE hidden = 0 AND folder_id IS NOT NULL GROUP BY folder_id) s
    WHERE s.folder_id = folders.id'''),
];
