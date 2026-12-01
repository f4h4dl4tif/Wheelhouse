import '../../database/sql_executor.dart';

/// Where a track's audio lives. Determines how it is opened for playback.
enum TrackSource {
  file,
  mediaStore,
  iosLibrary,

  /// macOS Music app library (played through the Music app).
  musicApp;

  String get dbValue => switch (this) {
        file => 'file',
        mediaStore => 'media_store',
        iosLibrary => 'ios_library',
        musicApp => 'music_app',
      };

  static TrackSource parse(String v) => switch (v) {
        'media_store' => mediaStore,
        'ios_library' => iosLibrary,
        'music_app' => musicApp,
        _ => file,
      };
}

/// A fully resolved track row (names joined in).
class Track {
  const Track({
    required this.id,
    required this.uri,
    required this.source,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    required this.albumId,
    required this.artistId,
    this.path,
    this.genre,
    this.composer,
    this.trackNo,
    this.discNo,
    this.year,
    this.durationMs = 0,
    this.bitrate,
    this.sampleRate,
    this.codec,
    this.format,
    this.artworkHash,
    this.playCount = 0,
    this.lastPlayed,
    this.dateAdded = 0,
    this.rating = 0,
    this.isFavorite = false,
    this.isAvailable = true,
    this.unavailableReason,
  });

  final int id;
  final String uri;
  final String? path;
  final TrackSource source;
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final int albumId;
  final int artistId;
  final String? genre;
  final String? composer;
  final int? trackNo;
  final int? discNo;
  final int? year;
  final int durationMs;
  final int? bitrate;
  final int? sampleRate;
  final String? codec;
  final String? format;
  final String? artworkHash;
  final int playCount;
  final int? lastPlayed;
  final int dateAdded;
  final int rating;
  final bool isFavorite;
  final bool isAvailable;
  final String? unavailableReason;

  Duration get duration => Duration(milliseconds: durationMs);

  /// Column list matching [Track.fromRow]; join with [trackJoins].
  static const String selectColumns = '''
    t.id, t.uri, t.path, t.source, t.title, t.album_id, t.artist_id,
    ar.name AS artist_name, al.title AS album_title, aa.name AS album_artist_name,
    g.name AS genre_name, c.name AS composer_name,
    t.track_no, t.disc_no, t.year, t.duration_ms, t.bitrate, t.sample_rate,
    t.codec, t.format, COALESCE(t.artwork_hash, al.artwork_hash) AS artwork,
    t.play_count, t.last_played, t.date_added, t.is_available, t.unavailable_reason,
    COALESCE(r.rating, 0) AS rating, (f.track_id IS NOT NULL) AS favorite''';

  static const String trackJoins = '''
    JOIN artists ar ON ar.id = t.artist_id
    JOIN albums al ON al.id = t.album_id
    JOIN artists aa ON aa.id = t.album_artist_id
    LEFT JOIN genres g ON g.id = t.genre_id
    LEFT JOIN composers c ON c.id = t.composer_id
    LEFT JOIN ratings r ON r.track_id = t.id
    LEFT JOIN favorites f ON f.track_id = t.id''';

  factory Track.fromRow(Row r) => Track(
        id: r.int_('id'),
        uri: r.str('uri'),
        path: r.strOrNull('path'),
        source: TrackSource.parse(r.str('source')),
        title: r.str('title'),
        albumId: r.int_('album_id'),
        artistId: r.int_('artist_id'),
        artist: r.str('artist_name'),
        album: r.str('album_title'),
        albumArtist: r.str('album_artist_name'),
        genre: r.strOrNull('genre_name'),
        composer: r.strOrNull('composer_name'),
        trackNo: r.intOrNull('track_no'),
        discNo: r.intOrNull('disc_no'),
        year: r.intOrNull('year'),
        durationMs: r.int_('duration_ms'),
        bitrate: r.intOrNull('bitrate'),
        sampleRate: r.intOrNull('sample_rate'),
        codec: r.strOrNull('codec'),
        format: r.strOrNull('format'),
        artworkHash: r.strOrNull('artwork'),
        playCount: r.int_('play_count'),
        lastPlayed: r.intOrNull('last_played'),
        dateAdded: r.int_('date_added'),
        isAvailable: r.boolean('is_available'),
        unavailableReason: r.strOrNull('unavailable_reason'),
        rating: r.int_('rating'),
        isFavorite: r.boolean('favorite'),
      );

  Track copyWith({int? rating, bool? isFavorite}) => Track(
        id: id,
        uri: uri,
        path: path,
        source: source,
        title: title,
        artist: artist,
        album: album,
        albumArtist: albumArtist,
        albumId: albumId,
        artistId: artistId,
        genre: genre,
        composer: composer,
        trackNo: trackNo,
        discNo: discNo,
        year: year,
        durationMs: durationMs,
        bitrate: bitrate,
        sampleRate: sampleRate,
        codec: codec,
        format: format,
        artworkHash: artworkHash,
        playCount: playCount,
        lastPlayed: lastPlayed,
        dateAdded: dateAdded,
        rating: rating ?? this.rating,
        isFavorite: isFavorite ?? this.isFavorite,
        isAvailable: isAvailable,
        unavailableReason: unavailableReason,
      );

  @override
  bool operator ==(Object other) =>
      other is Track &&
      other.id == id &&
      other.rating == rating &&
      other.isFavorite == isFavorite &&
      other.playCount == playCount;

  @override
  int get hashCode => Object.hash(id, rating, isFavorite, playCount);
}

/// An artist, genre or composer row as listed in a browse menu.
class NamedEntry {
  const NamedEntry({required this.id, required this.name, this.count = 0});
  final int id;
  final String name;
  final int count;
}

class AlbumEntry {
  const AlbumEntry({
    required this.id,
    required this.title,
    required this.artist,
    required this.artistId,
    this.year,
    this.artworkHash,
    this.trackCount = 0,
  });
  final int id;
  final String title;
  final String artist;
  final int artistId;
  final int? year;
  final String? artworkHash;
  final int trackCount;

  static const String selectColumns = '''
    al.id, al.title, al.year, al.artwork_hash, al.track_count,
    al.album_artist_id, ar.name AS artist_name''';

  factory AlbumEntry.fromRow(Row r) => AlbumEntry(
        id: r.int_('id'),
        title: r.str('title'),
        year: r.intOrNull('year'),
        artworkHash: r.strOrNull('artwork_hash'),
        trackCount: r.int_('track_count'),
        artistId: r.int_('album_artist_id'),
        artist: r.str('artist_name'),
      );
}

enum PlaylistKind { manual, smart }

class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.kind,
    this.smartRules,
    this.trackCount = 0,
  });
  final int id;
  final String name;
  final PlaylistKind kind;
  final String? smartRules;
  final int trackCount;
}

enum FolderKind {
  user,
  auto,
  mediaStore,
  iosLibrary;

  String get dbValue => switch (this) {
        user => 'user',
        auto => 'auto',
        mediaStore => 'media_store',
        iosLibrary => 'ios_library',
      };

  static FolderKind parse(String v) => switch (v) {
        'auto' => auto,
        'media_store' => mediaStore,
        'ios_library' => iosLibrary,
        _ => user,
      };
}

class LibraryFolder {
  const LibraryFolder({
    required this.id,
    required this.path,
    required this.displayName,
    required this.kind,
    this.excluded = false,
    this.bookmark,
    this.platformUri,
    this.isAvailable = true,
    this.lastScannedAt,
    this.trackCount = 0,
  });
  final int id;
  final String path;
  final String displayName;
  final FolderKind kind;
  final bool excluded;
  final List<int>? bookmark;
  final String? platformUri;
  final bool isAvailable;
  final int? lastScannedAt;
  final int trackCount;

  factory LibraryFolder.fromRow(Row r) => LibraryFolder(
        id: r.int_('id'),
        path: r.str('path'),
        displayName: r.str('display_name'),
        kind: FolderKind.parse(r.str('kind')),
        excluded: r.boolean('excluded'),
        bookmark: (r['bookmark'] as List<int>?),
        platformUri: r.strOrNull('platform_uri'),
        isAvailable: r.boolean('is_available'),
        lastScannedAt: r.intOrNull('last_scanned_at'),
        trackCount: r.int_('track_count'),
      );
}

class ScanRecord {
  const ScanRecord({
    required this.id,
    required this.startedAt,
    required this.status,
    required this.trigger,
    this.finishedAt,
    this.filesSeen = 0,
    this.added = 0,
    this.updated = 0,
    this.moved = 0,
    this.removed = 0,
    this.offline = 0,
    this.errors = 0,
    this.errorSample,
  });
  final int id;
  final int startedAt;
  final int? finishedAt;
  final String status;
  final String trigger;
  final int filesSeen;
  final int added;
  final int updated;
  final int moved;
  final int removed;
  final int offline;
  final int errors;
  final String? errorSample;

  factory ScanRecord.fromRow(Row r) => ScanRecord(
        id: r.int_('id'),
        startedAt: r.int_('started_at'),
        finishedAt: r.intOrNull('finished_at'),
        status: r.str('status'),
        trigger: r.str('trigger'),
        filesSeen: r.int_('files_seen'),
        added: r.int_('added'),
        updated: r.int_('updated'),
        moved: r.int_('moved'),
        removed: r.int_('removed'),
        offline: r.int_('offline'),
        errors: r.int_('errors'),
        errorSample: r.strOrNull('error_sample'),
      );
}
