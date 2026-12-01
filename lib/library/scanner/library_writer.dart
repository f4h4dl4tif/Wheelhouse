import '../../core/text.dart';
import '../../database/direct_executor.dart';
import '../metadata/track_metadata.dart';

const unknownArtist = 'Unknown Artist';
const unknownAlbum = 'Unknown Album';
const variousArtists = 'Various Artists';

/// A file (or platform media item) about to be written to the library.
class TrackInput {
  TrackInput({
    required this.uri,
    required this.source,
    required this.metadata,
    this.path,
    this.folderId,
    this.fileSize = 0,
    this.fileMtime = 0,
    this.quickHash,
    this.artworkKey,
  });

  final String uri;
  final String? path;
  final String source; // file | media_store | ios_library
  final int? folderId;
  final int fileSize;
  final int fileMtime;
  final String? quickHash;
  final String? artworkKey;
  final TrackMetadata metadata;
}

/// Synchronous writer used by the scanner isolate. Normalises artists,
/// albums, genres and composers through in-memory id caches so a 100k-track
/// scan does not issue a lookup query per tag.
class LibraryWriter {
  LibraryWriter(this.db) {
    _load('artists', _artists);
    _load('genres', _genres);
    _load('composers', _composers);
    for (final row in db.selectSync('SELECT id, title_key, album_artist_id FROM albums').iter) {
      _albums['${row.str('title_key')}\u0000${row.int_('album_artist_id')}'] = row.int_('id');
    }
  }

  final DirectSqlExecutor db;
  final Map<String, int> _artists = {};
  final Map<String, int> _genres = {};
  final Map<String, int> _composers = {};
  final Map<String, int> _albums = {};

  void _load(String table, Map<String, int> into) {
    for (final row in db.selectSync('SELECT id, name_key FROM $table').iter) {
      into[row.str('name_key')] = row.int_('id');
    }
  }

  int _named(String table, Map<String, int> cache, String name) {
    final key = identityKey(name);
    final cached = cache[key];
    if (cached != null) return cached;
    final r = db.executeSync(
      'INSERT INTO $table (name, name_key, sort_name) VALUES (?, ?, ?)',
      [name, key, sortKey(name)],
    );
    return cache[key] = r.lastId;
  }

  int artistId(String name) => _named('artists', _artists, name);
  int? genreId(String? name) => name == null ? null : _named('genres', _genres, name);
  int? composerId(String? name) => name == null ? null : _named('composers', _composers, name);

  int albumId(String title, int albumArtistId, {int? year, required bool compilation}) {
    final key = '${identityKey(title)}\u0000$albumArtistId';
    final cached = _albums[key];
    if (cached != null) return cached;
    final r = db.executeSync(
      'INSERT INTO albums (title, title_key, sort_title, album_artist_id, year, is_compilation) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [title, identityKey(title), sortKey(title), albumArtistId, year, if (compilation) 1 else 0],
    );
    return _albums[key] = r.lastId;
  }

  /// Inserts or updates the track for [input.uri]. Returns `(id, inserted)`.
  (int, bool) upsert(TrackInput input, {required int now, required int generation, int? existingId}) {
    final m = input.metadata;
    final artistName = m.artist ?? m.albumArtist ?? unknownArtist;
    final albumArtistName = m.albumArtist ?? (m.compilation ? variousArtists : artistName);
    final albumTitle = m.album ?? unknownAlbum;

    final artist = artistId(artistName);
    final albumArtist = albumArtistName == artistName ? artist : artistId(albumArtistName);
    final album = albumId(albumTitle, albumArtist, year: m.year, compilation: m.compilation);
    final genre = genreId(m.genre);
    final composer = composerId(m.composer);

    final values = <Object?>[
      input.uri, input.path, input.source, input.folderId, input.fileSize, input.fileMtime,
      input.quickHash, m.title, sortKey(m.title), artist, album, albumArtist, genre, composer,
      m.trackNumber, m.trackTotal, m.discNumber, m.discTotal, m.year, m.duration.inMilliseconds,
      m.bitrateKbps, m.sampleRate, m.codec, m.format, input.artworkKey, now, generation,
    ];

    int id;
    bool inserted;
    if (existingId != null) {
      db.executeSync('''
        UPDATE tracks SET uri = ?, path = ?, source = ?, folder_id = ?, file_size = ?, file_mtime = ?,
          quick_hash = ?, title = ?, title_sort = ?, artist_id = ?, album_id = ?, album_artist_id = ?,
          genre_id = ?, composer_id = ?, track_no = ?, track_total = ?, disc_no = ?, disc_total = ?,
          year = ?, duration_ms = ?, bitrate = ?, sample_rate = ?, codec = ?, format = ?,
          artwork_hash = ?, date_modified = ?, scan_generation = ?,
          is_available = 1, unavailable_reason = NULL, missing_since = NULL
        WHERE id = ?''', [...values, existingId]);
      id = existingId;
      inserted = false;
    } else {
      final r = db.executeSync('''
        INSERT INTO tracks (uri, path, source, folder_id, file_size, file_mtime, quick_hash, title,
          title_sort, artist_id, album_id, album_artist_id, genre_id, composer_id, track_no,
          track_total, disc_no, disc_total, year, duration_ms, bitrate, sample_rate, codec, format,
          artwork_hash, date_modified, scan_generation, date_added)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
          [...values, now]);
      id = r.lastId;
      inserted = true;
      if (m.embeddedRating != null) {
        db.executeSync(
          'INSERT OR IGNORE INTO ratings (track_id, rating, updated_at) VALUES (?, ?, ?)',
          [id, m.embeddedRating, now],
        );
      }
    }

    db.executeSync('DELETE FROM tracks_fts WHERE rowid = ?', [id]);
    db.executeSync(
      'INSERT INTO tracks_fts (rowid, title, artist, album, composer, genre) VALUES (?, ?, ?, ?, ?, ?)',
      [id, m.title, artistName == albumArtistName ? artistName : '$artistName $albumArtistName',
        albumTitle, m.composer ?? '', m.genre ?? ''],
    );
    return (id, inserted);
  }

  /// Re-links a moved file: the old row (with its ratings, playlist entries
  /// and history) takes over the new row's location and metadata.
  void relinkMoved({required int oldId, required int newId}) {
    db.executeSync("UPDATE tracks SET uri = uri || '#relinking' WHERE id = ?", [newId]);
    db.executeSync('''
      UPDATE tracks SET (uri, path, source, folder_id, file_size, file_mtime, quick_hash, title,
          title_sort, artist_id, album_id, album_artist_id, genre_id, composer_id, track_no,
          track_total, disc_no, disc_total, year, duration_ms, bitrate, sample_rate, codec, format,
          artwork_hash, date_modified, scan_generation) =
        (SELECT replace(uri, '#relinking', ''), path, source, folder_id, file_size, file_mtime,
          quick_hash, title, title_sort, artist_id, album_id, album_artist_id, genre_id,
          composer_id, track_no, track_total, disc_no, disc_total, year, duration_ms, bitrate,
          sample_rate, codec, format, artwork_hash, date_modified, scan_generation
         FROM tracks WHERE id = ?),
        is_available = 1, unavailable_reason = NULL, missing_since = NULL
      WHERE id = ?''', [newId, oldId]);
    db.executeSync('DELETE FROM tracks WHERE id = ?', [newId]);
    db.executeSync('DELETE FROM tracks_fts WHERE rowid = ?', [oldId]);
    db.executeSync('UPDATE tracks_fts SET rowid = ? WHERE rowid = ?', [oldId, newId]);
  }
}
