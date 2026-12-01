/// Versioned schema migrations for the Wheelhouse library database.
///
/// Rules:
/// * Migrations are append-only. Never edit a shipped migration; add a new one.
/// * Each migration runs inside a transaction together with the
///   `PRAGMA user_version` bump, so a failure leaves the previous version
///   intact.
/// * Music files are referenced (uri/path), never copied.
library;

class Migration {
  const Migration(this.version, this.statements, {this.description = ''});
  final int version;
  final String description;
  final List<String> statements;
}

const List<Migration> migrations = [
  Migration(1, _v1, description: 'Initial normalised library schema'),
  Migration(2, _v2, description: 'External ids for imported playlists'),
];

int get latestSchemaVersion => migrations.last.version;

const List<String> _v1 = [
  // ---------------------------------------------------------------- folders
  '''
  CREATE TABLE folders (
    id              INTEGER PRIMARY KEY,
    path            TEXT    NOT NULL UNIQUE,
    display_name    TEXT    NOT NULL,
    kind            TEXT    NOT NULL DEFAULT 'user',   -- user | auto | media_store | ios_library
    excluded        INTEGER NOT NULL DEFAULT 0,        -- 1 = exclusion rule, subtree skipped
    bookmark        BLOB,                              -- Apple security-scoped bookmark
    platform_uri    TEXT,                              -- Android SAF tree URI, if any
    is_available    INTEGER NOT NULL DEFAULT 1,
    last_scanned_at INTEGER,
    track_count     INTEGER NOT NULL DEFAULT 0,
    created_at      INTEGER NOT NULL
  )''',

  // ---------------------------------------------------------- name entities
  '''
  CREATE TABLE artists (
    id                     INTEGER PRIMARY KEY,
    name                   TEXT    NOT NULL,
    name_key               TEXT    NOT NULL UNIQUE,
    sort_name              TEXT    NOT NULL,
    track_count            INTEGER NOT NULL DEFAULT 0, -- visible tracks as track artist
    album_artist_track_count INTEGER NOT NULL DEFAULT 0, -- visible tracks as album artist
    album_count            INTEGER NOT NULL DEFAULT 0
  )''',
  'CREATE INDEX idx_artists_sort ON artists(sort_name)',
  '''
  CREATE TABLE albums (
    id              INTEGER PRIMARY KEY,
    title           TEXT    NOT NULL,
    title_key       TEXT    NOT NULL,
    sort_title      TEXT    NOT NULL,
    album_artist_id INTEGER NOT NULL REFERENCES artists(id),
    year            INTEGER,
    artwork_hash    TEXT,
    is_compilation  INTEGER NOT NULL DEFAULT 0,
    track_count     INTEGER NOT NULL DEFAULT 0,
    duration_ms     INTEGER NOT NULL DEFAULT 0,
    UNIQUE (title_key, album_artist_id)
  )''',
  'CREATE INDEX idx_albums_sort ON albums(sort_title)',
  'CREATE INDEX idx_albums_artist ON albums(album_artist_id, year, sort_title)',
  '''
  CREATE TABLE genres (
    id          INTEGER PRIMARY KEY,
    name        TEXT    NOT NULL,
    name_key    TEXT    NOT NULL UNIQUE,
    sort_name   TEXT    NOT NULL,
    track_count INTEGER NOT NULL DEFAULT 0
  )''',
  'CREATE INDEX idx_genres_sort ON genres(sort_name)',
  '''
  CREATE TABLE composers (
    id          INTEGER PRIMARY KEY,
    name        TEXT    NOT NULL,
    name_key    TEXT    NOT NULL UNIQUE,
    sort_name   TEXT    NOT NULL,
    track_count INTEGER NOT NULL DEFAULT 0
  )''',
  'CREATE INDEX idx_composers_sort ON composers(sort_name)',

  // ----------------------------------------------------------------- tracks
  '''
  CREATE TABLE tracks (
    id               INTEGER PRIMARY KEY,
    uri              TEXT    NOT NULL UNIQUE,   -- playable reference (file path, content://, ipod-library://)
    path             TEXT,                      -- filesystem path when known
    source           TEXT    NOT NULL DEFAULT 'file', -- file | media_store | ios_library
    folder_id        INTEGER REFERENCES folders(id) ON DELETE SET NULL,
    file_size        INTEGER NOT NULL DEFAULT 0,
    file_mtime       INTEGER NOT NULL DEFAULT 0,
    quick_hash       TEXT,                      -- content fingerprint for duplicate/move detection
    title            TEXT    NOT NULL,
    title_sort       TEXT    NOT NULL,
    artist_id        INTEGER NOT NULL REFERENCES artists(id),
    album_id         INTEGER NOT NULL REFERENCES albums(id),
    album_artist_id  INTEGER NOT NULL REFERENCES artists(id),
    genre_id         INTEGER REFERENCES genres(id),
    composer_id      INTEGER REFERENCES composers(id),
    track_no         INTEGER,
    track_total      INTEGER,
    disc_no          INTEGER,
    disc_total       INTEGER,
    year             INTEGER,
    duration_ms      INTEGER NOT NULL DEFAULT 0,
    bitrate          INTEGER,                   -- kbit/s
    sample_rate      INTEGER,                   -- Hz
    codec            TEXT,                      -- mp3 | aac | alac | flac | pcm | vorbis | opus | ...
    format           TEXT,                      -- container/extension: mp3, m4a, flac, wav, aiff, ogg, opus
    artwork_hash     TEXT,
    date_added       INTEGER NOT NULL,
    date_modified    INTEGER NOT NULL,
    play_count       INTEGER NOT NULL DEFAULT 0,
    skip_count       INTEGER NOT NULL DEFAULT 0,
    last_played      INTEGER,
    is_available     INTEGER NOT NULL DEFAULT 1,
    unavailable_reason TEXT,                    -- missing | volume_offline | protected | cloud | unsupported
    missing_since    INTEGER,
    duplicate_of     INTEGER REFERENCES tracks(id) ON DELETE SET NULL,
    hidden           INTEGER NOT NULL DEFAULT 0, -- derived: unavailable, or duplicate while duplicates hidden
    scan_generation  INTEGER NOT NULL DEFAULT 0
  )''',
  'CREATE INDEX idx_tracks_title ON tracks(hidden, title_sort)',
  'CREATE INDEX idx_tracks_album ON tracks(album_id, disc_no, track_no, title_sort)',
  'CREATE INDEX idx_tracks_artist ON tracks(artist_id, album_id)',
  'CREATE INDEX idx_tracks_album_artist ON tracks(album_artist_id, album_id)',
  'CREATE INDEX idx_tracks_genre ON tracks(genre_id, hidden)',
  'CREATE INDEX idx_tracks_composer ON tracks(composer_id, hidden)',
  'CREATE INDEX idx_tracks_added ON tracks(hidden, date_added DESC)',
  'CREATE INDEX idx_tracks_played ON tracks(hidden, last_played DESC)',
  'CREATE INDEX idx_tracks_play_count ON tracks(hidden, play_count DESC)',
  'CREATE INDEX idx_tracks_quick_hash ON tracks(quick_hash)',
  'CREATE INDEX idx_tracks_folder ON tracks(folder_id)',
  'CREATE INDEX idx_tracks_artwork ON tracks(artwork_hash)',

  // Full-text search over the fields the Search screen matches.
  '''
  CREATE VIRTUAL TABLE tracks_fts USING fts5(
    title, artist, album, composer, genre,
    tokenize = 'unicode61 remove_diacritics 2',
    prefix = '1 2 3'
  )''',

  // -------------------------------------------------------------- user data
  // User data references tracks by id and survives rescans, moves (via
  // quick_hash re-linking) and theme changes.
  '''
  CREATE TABLE ratings (
    track_id   INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,
    rating     INTEGER NOT NULL CHECK (rating BETWEEN 1 AND 5),
    updated_at INTEGER NOT NULL
  )''',
  '''
  CREATE TABLE favorites (
    track_id INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,
    added_at INTEGER NOT NULL
  )''',
  'CREATE INDEX idx_favorites_added ON favorites(added_at DESC)',
  '''
  CREATE TABLE playlists (
    id          INTEGER PRIMARY KEY,
    name        TEXT    NOT NULL,
    kind        TEXT    NOT NULL DEFAULT 'manual',  -- manual | smart
    smart_rules TEXT,                               -- JSON, see SmartPlaylistRules
    sort_order  INTEGER NOT NULL DEFAULT 0,
    created_at  INTEGER NOT NULL,
    updated_at  INTEGER NOT NULL
  )''',
  '''
  CREATE TABLE playlist_tracks (
    id          INTEGER PRIMARY KEY,
    playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    track_id    INTEGER NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
    position    INTEGER NOT NULL,
    added_at    INTEGER NOT NULL
  )''',
  'CREATE INDEX idx_playlist_tracks_order ON playlist_tracks(playlist_id, position)',
  'CREATE INDEX idx_playlist_tracks_track ON playlist_tracks(track_id)',
  '''
  CREATE TABLE playback_history (
    id          INTEGER PRIMARY KEY,
    track_id    INTEGER NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
    played_at   INTEGER NOT NULL,
    listened_ms INTEGER NOT NULL,
    completed   INTEGER NOT NULL DEFAULT 0
  )''',
  'CREATE INDEX idx_history_played ON playback_history(played_at DESC)',
  'CREATE INDEX idx_history_track ON playback_history(track_id)',

  // ------------------------------------------------------- scan & settings
  '''
  CREATE TABLE scan_history (
    id           INTEGER PRIMARY KEY,
    started_at   INTEGER NOT NULL,
    finished_at  INTEGER,
    status       TEXT    NOT NULL,   -- running | completed | cancelled | failed
    trigger      TEXT    NOT NULL,   -- manual | launch | watch | folder_added
    files_seen   INTEGER NOT NULL DEFAULT 0,
    added        INTEGER NOT NULL DEFAULT 0,
    updated      INTEGER NOT NULL DEFAULT 0,
    moved        INTEGER NOT NULL DEFAULT 0,
    removed      INTEGER NOT NULL DEFAULT 0,
    offline      INTEGER NOT NULL DEFAULT 0,
    errors       INTEGER NOT NULL DEFAULT 0,
    error_sample TEXT
  )''',
  '''
  CREATE TABLE artwork_cache (
    hash        TEXT    PRIMARY KEY,
    file_name   TEXT    NOT NULL,
    byte_size   INTEGER NOT NULL,
    last_access INTEGER NOT NULL
  )''',
  'CREATE INDEX idx_artwork_access ON artwork_cache(last_access)',
  '''
  CREATE TABLE app_settings (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
  )''',
];

/// v2: playlists imported from another library (the Music app on macOS)
/// remember their source id, so re-importing updates them in place.
const List<String> _v2 = [
  'ALTER TABLE playlists ADD COLUMN external_id TEXT',
  'CREATE UNIQUE INDEX idx_playlists_external ON playlists(external_id) WHERE external_id IS NOT NULL',
];
