import 'package:path/path.dart' as p;

import '../../core/text.dart';
import '../../database/sql_executor.dart';
import '../../playback/music_app_engine.dart';

/// One song from the Music app library (macOS, via iTunesLibrary).
class MusicAppTrack {
  const MusicAppTrack({
    required this.id,
    required this.title,
    this.artist,
    this.path,
    this.durationMs = 0,
    this.plays = 0,
    this.lastPlayed,
    this.rating = 0,
    this.protected = false,
    this.cloud = false,
  });

  factory MusicAppTrack.fromMap(Map<Object?, Object?> m) => MusicAppTrack(
        id: m['id']! as String,
        title: m['title'] as String? ?? '',
        artist: m['artist'] as String?,
        path: m['path'] as String?,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        plays: (m['plays'] as num?)?.toInt() ?? 0,
        lastPlayed: (m['lastPlayed'] as num?)?.toInt(),
        rating: (m['rating'] as num?)?.toInt() ?? 0,
        protected: m['protected'] == true,
        cloud: m['cloud'] == true,
      );

  /// Music's persistent id (hex).
  final String id;
  final String title;
  final String? artist;

  /// Local file path; null for cloud-only and subscription items.
  final String? path;
  final int durationMs;
  final int plays;
  final int? lastPlayed;

  /// 0–100 as stored by Music (20 per star); 0 = unrated or computed.
  final int rating;
  final bool protected;
  final bool cloud;

  int get stars => rating <= 0 ? 0 : ((rating + 10) ~/ 20).clamp(1, 5);
}

enum MusicAppPlaylistKind { regular, smart, folder }

class MusicAppPlaylist {
  const MusicAppPlaylist({
    required this.id,
    required this.name,
    required this.kind,
    this.parent,
    this.items = const [],
  });

  factory MusicAppPlaylist.fromMap(Map<Object?, Object?> m) => MusicAppPlaylist(
        id: m['id']! as String,
        name: m['name'] as String? ?? '',
        kind: switch (m['kind']) {
          'smart' => MusicAppPlaylistKind.smart,
          'folder' => MusicAppPlaylistKind.folder,
          _ => MusicAppPlaylistKind.regular,
        },
        parent: m['parent'] as String?,
        items: [for (final i in (m['items'] as List<Object?>? ?? const [])) i! as String],
      );

  final String id;
  final String name;
  final MusicAppPlaylistKind kind;

  /// Id of the enclosing playlist folder, if any.
  final String? parent;

  /// Track ids in playlist order (duplicates allowed).
  final List<String> items;
}

/// Everything read from the Music app in one pass.
class MusicAppSnapshot {
  const MusicAppSnapshot({
    this.tracks = const [],
    this.playlists = const [],
    this.loved = const [],
    this.favorites = const [],
    this.favoritesError,
  });

  factory MusicAppSnapshot.fromMap(Map<Object?, Object?> m) => MusicAppSnapshot(
        tracks: [
          for (final t in (m['tracks'] as List<Object?>? ?? const []))
            MusicAppTrack.fromMap(t! as Map<Object?, Object?>),
        ],
        playlists: [
          for (final pl in (m['playlists'] as List<Object?>? ?? const []))
            MusicAppPlaylist.fromMap(pl! as Map<Object?, Object?>),
        ],
        loved: [for (final id in (m['loved'] as List<Object?>? ?? const [])) id! as String],
        favorites: [for (final id in (m['favorites'] as List<Object?>? ?? const [])) id! as String],
        favoritesError: m['favoritesError'] as String?,
      );

  final List<MusicAppTrack> tracks;
  final List<MusicAppPlaylist> playlists;

  /// Ids from Music's Loved playlist (older Music versions only).
  final List<String> loved;

  /// Ids of songs marked Favourite, read through Music's scripting
  /// interface (lower-case hex, like [MusicAppTrack.id]).
  final List<String> favorites;

  /// Why [favorites] could not be read: `denied` (no Automation consent),
  /// `notFound`, `unsupported` or `error <code>`. Null on success.
  final String? favoritesError;
}

class MusicAppImportResult {
  MusicAppImportResult();

  int musicSongs = 0;
  int matched = 0;

  /// Matched by title, artist and length because the path differed.
  int matchedByTags = 0;
  int ratings = 0;
  int playCounts = 0;
  int favorites = 0;
  int playlistsCreated = 0;
  int playlistsUpdated = 0;

  /// Smart playlists imported as a fixed list of their current songs.
  int smartSnapshots = 0;

  /// Playlists none of whose songs are in the Wheelhouse library.
  int playlistsSkipped = 0;

  /// Subscription (DRM) or cloud-only songs: no readable file exists.
  int unmatchedProtected = 0;

  /// Local files Music knows about that Wheelhouse has not indexed.
  int unmatchedNotIndexed = 0;

  /// Folders holding most of [unmatchedNotIndexed], most common first.
  List<String> suggestedFolders = const [];

  int get playlistsImported => playlistsCreated + playlistsUpdated;
}

/// Applies a [MusicAppSnapshot] to the Wheelhouse library.
///
/// Songs are matched to indexed files by path, then (for files whose path
/// spelling differs) by title + artist + length when that is unambiguous.
/// The import never adds files to the library and never writes to Music.
///
/// Merge rules, chosen so re-importing is safe:
/// * star ratings set in Music replace Wheelhouse's; songs unrated in Music
///   keep their Wheelhouse rating;
/// * play count and last played take the larger value, so counts are never
///   doubled by importing twice;
/// * Music favourites (Loved) are added to Favourites; nothing is removed;
/// * playlists are matched by Music's persistent id: a re-import renames
///   and refills the playlist imported earlier instead of duplicating it.
///   Smart playlists arrive as a fixed list of their current songs.
class MusicAppImporter {
  MusicAppImporter(this._db, {int Function()? clock})
      : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SqlExecutor _db;
  final int Function() _now;

  static const externalPrefix = 'music:';

  /// Path comparison key: case-insensitive (the default macOS volume format)
  /// and independent of Unicode normalisation (NFC vs NFD file names).
  static String pathKey(String path) =>
      foldDiacritics(path.toLowerCase()).replaceAll(_combining, '');
  static final _combining = RegExp('[̀-ͯ]');

  static String _tagKey(String title, String? artist, int seconds) =>
      '${identityKey(title)}\u0001${identityKey(artist ?? '')}\u0001$seconds';

  Future<MusicAppImportResult> apply(MusicAppSnapshot snap) async {
    final result = MusicAppImportResult()..musicSongs = snap.tracks.length;
    final now = _now();

    // ---------------------------------------------------------- match songs
    final rows = await _db.select('''
      SELECT t.id, t.uri, t.path, t.title, a.name AS artist, t.duration_ms
      FROM tracks t JOIN artists a ON a.id = t.artist_id''');
    final byPath = <String, int>{};
    final byPathKey = <String, int>{};
    final byTags = <String, int?>{}; // null marks an ambiguous key
    final byMusicUri = <String, int>{}; // Music-library entries (macOS)
    for (final r in rows.iter) {
      final id = r.int_('id');
      final uri = r.str('uri');
      if (uri.startsWith('$musicAppScheme://')) byMusicUri[uri] = id;
      final path = r.strOrNull('path');
      if (path != null) {
        byPath[path] = id;
        byPathKey[pathKey(path)] = id;
      }
      final key = _tagKey(r.str('title'), r.str('artist'), (r.int_('duration_ms') / 1000).round());
      byTags[key] = byTags.containsKey(key) ? null : id;
    }

    final idFor = <String, int>{}; // Music id -> Wheelhouse track id
    final notIndexedDirs = <String, int>{};
    for (final t in snap.tracks) {
      final path = t.path;
      int? id;
      if (path != null) id = byPath[path] ?? byPathKey[pathKey(path)];
      // Songs without a usable file (Apple Music subscription, cloud) are
      // listed as Music-library entries when that setting is on.
      id ??= byMusicUri[musicAppUri(t.id).toString()];
      if (id == null && t.title.isNotEmpty) {
        final s = (t.durationMs / 1000).round();
        for (final d in const [0, -1, 1]) {
          final hit = byTags[_tagKey(t.title, t.artist, s + d)];
          if (hit != null) {
            id = hit;
            result.matchedByTags++;
            break;
          }
        }
      }
      if (id != null) {
        idFor[t.id] = id;
        result.matched++;
      } else if (path == null || t.protected) {
        result.unmatchedProtected++;
      } else {
        result.unmatchedNotIndexed++;
        // Music's layout is <root>/<Artist>/<Album>/<file>: suggest <root>.
        final dir = p.dirname(p.dirname(p.dirname(path)));
        notIndexedDirs[dir] = (notIndexedDirs[dir] ?? 0) + 1;
      }
    }
    result.suggestedFolders = (notIndexedDirs.entries.toList()..sort((a, b) => b.value - a.value))
        .take(3)
        .map((e) => e.key)
        .toList();

    final commands = <SqlCommand>[];

    // ------------------------------------------- ratings, plays, favourites
    for (final t in snap.tracks) {
      final id = idFor[t.id];
      if (id == null) continue;
      if (t.stars > 0) {
        result.ratings++;
        commands.add(SqlCommand(
          'INSERT INTO ratings (track_id, rating, updated_at) VALUES (?, ?, ?) '
          'ON CONFLICT(track_id) DO UPDATE SET rating = excluded.rating, updated_at = excluded.updated_at',
          [id, t.stars, now],
        ));
      }
      if (t.plays > 0 || t.lastPlayed != null) {
        result.playCounts++;
        commands.add(SqlCommand(
          'UPDATE tracks SET play_count = MAX(play_count, ?), '
          'last_played = CASE WHEN ? IS NOT NULL AND (last_played IS NULL OR last_played < ?) '
          'THEN ? ELSE last_played END WHERE id = ?',
          [t.plays, t.lastPlayed, t.lastPlayed, t.lastPlayed, id],
        ));
      }
    }
    for (final musicId in {...snap.loved, ...snap.favorites}) {
      final id = idFor[musicId];
      if (id == null) continue;
      result.favorites++;
      commands.add(SqlCommand('INSERT OR IGNORE INTO favorites (track_id, added_at) VALUES (?, ?)', [id, now]));
    }

    // ------------------------------------------------------------ playlists
    final existing = <String, int>{
      for (final r in (await _db.select(
        "SELECT id, external_id FROM playlists WHERE external_id LIKE '$externalPrefix%'",
      )).iter)
        r.str('external_id'): r.int_('id'),
    };
    final names = _displayNames(snap.playlists);
    var order = (await _db.select('SELECT COALESCE(MAX(sort_order), 0) AS m FROM playlists'))[0].int_('m');

    for (final pl in snap.playlists) {
      if (pl.kind == MusicAppPlaylistKind.folder) continue;
      final trackIds = [for (final i in pl.items) ?idFor[i]];
      final ext = '$externalPrefix${pl.id}';
      final known = existing[ext];
      if (trackIds.isEmpty && known == null) {
        result.playlistsSkipped++;
        continue;
      }
      final name = _validName(names[pl.id] ?? pl.name);
      if (pl.kind == MusicAppPlaylistKind.smart) result.smartSnapshots++;
      if (known != null) {
        result.playlistsUpdated++;
        commands
          ..add(SqlCommand('UPDATE playlists SET name = ?, updated_at = ? WHERE id = ?', [name, now, known]))
          ..add(SqlCommand('DELETE FROM playlist_tracks WHERE playlist_id = ?', [known]));
      } else {
        result.playlistsCreated++;
        commands.add(SqlCommand(
          'INSERT INTO playlists (name, kind, sort_order, created_at, updated_at, external_id) '
          "VALUES (?, 'manual', ?, ?, ?, ?)",
          [name, ++order, now, now, ext],
        ));
      }
      for (var i = 0; i < trackIds.length; i++) {
        commands.add(SqlCommand(
          'INSERT INTO playlist_tracks (playlist_id, track_id, position, added_at) '
          'VALUES ((SELECT id FROM playlists WHERE external_id = ?), ?, ?, ?)',
          [ext, trackIds[i], i, now],
        ));
      }
    }

    if (commands.isNotEmpty) await _db.batch(commands);
    return result;
  }

  /// Playlist names, with the enclosing folder appended when two imported
  /// playlists would otherwise share a name: "Chill (Summer)".
  static Map<String, String> _displayNames(List<MusicAppPlaylist> all) {
    final byId = {for (final pl in all) pl.id: pl};
    final counts = <String, int>{};
    for (final pl in all) {
      if (pl.kind == MusicAppPlaylistKind.folder) continue;
      counts[identityKey(pl.name)] = (counts[identityKey(pl.name)] ?? 0) + 1;
    }
    return {
      for (final pl in all)
        if (pl.kind != MusicAppPlaylistKind.folder)
          pl.id: (counts[identityKey(pl.name)] ?? 0) > 1 && byId[pl.parent] != null
              ? '${pl.name} (${byId[pl.parent]!.name})'
              : pl.name,
    };
  }

  static String _validName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'Untitled Playlist';
    return trimmed.length > 120 ? trimmed.substring(0, 120) : trimmed;
  }
}
