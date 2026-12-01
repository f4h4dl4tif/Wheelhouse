/// Messages exchanged between the UI isolate and the scanner isolate.
/// Everything here is plain data so it can cross isolate boundaries.
library;

enum ScanTrigger { manual, launch, watch, folderAdded }

enum ScanPhase { preparing, discovering, indexing, finalizing, done }

class ScanRoot {
  const ScanRoot({required this.folderId, required this.path});
  final int folderId;
  final String path;
}

/// A media item supplied by a platform library (Android MediaStore or the
/// Apple media library) rather than discovered by walking folders.
class ExternalMediaItem {
  const ExternalMediaItem({
    required this.uri,
    required this.source,
    required this.title,
    this.path,
    this.size = 0,
    this.modifiedMs = 0,
    this.artist,
    this.album,
    this.albumArtist,
    this.genre,
    this.composer,
    this.trackNumber,
    this.discNumber,
    this.year,
    this.durationMs = 0,
    this.bitrateKbps,
    this.mime,
    this.artworkKey,
    this.unavailableReason,
  });

  final String uri;
  final String source; // media_store | ios_library
  final String? path;
  final int size;
  final int modifiedMs;
  final String title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? genre;
  final String? composer;
  final int? trackNumber;
  final int? discNumber;
  final int? year;
  final int durationMs;
  final int? bitrateKbps;
  final String? mime;

  /// Lazy artwork key (`ms:<albumId>` / `ios:<persistentId>`).
  final String? artworkKey;

  /// Non-null for items that exist but cannot be played (DRM, cloud-only).
  final String? unavailableReason;

  factory ExternalMediaItem.fromMap(Map<Object?, Object?> m) {
    int? i(String k) => (m[k] as num?)?.toInt();
    String? s(String k) {
      final v = m[k];
      return v is String && v.trim().isNotEmpty ? v : null;
    }

    return ExternalMediaItem(
      uri: m['uri']! as String,
      source: m['source']! as String,
      path: s('path'),
      size: i('size') ?? 0,
      modifiedMs: i('modifiedMs') ?? 0,
      title: s('title') ?? 'Untitled',
      artist: s('artist'),
      album: s('album'),
      albumArtist: s('albumArtist'),
      genre: s('genre'),
      composer: s('composer'),
      trackNumber: i('trackNumber'),
      discNumber: i('discNumber'),
      year: i('year'),
      durationMs: i('durationMs') ?? 0,
      bitrateKbps: i('bitrateKbps'),
      mime: s('mime'),
      artworkKey: s('artworkKey'),
      unavailableReason: s('unavailableReason'),
    );
  }
}

class ScanRequest {
  const ScanRequest({
    required this.dbPath,
    required this.artworkDir,
    required this.roots,
    required this.exclusions,
    required this.trigger,
    required this.hideDuplicates,
    required this.artworkLimitBytes,
    this.externalItems,
    this.externalSources = const [],
    this.forceRescan = false,
    this.includeFilters = const [],
  });

  final String? dbPath; // null = in-memory (tests only)
  final String artworkDir;
  final List<ScanRoot> roots;
  final List<String> exclusions;
  final ScanTrigger trigger;
  final bool hideDuplicates;
  final int artworkLimitBytes;

  /// Items from platform libraries; null when not applicable.
  final List<ExternalMediaItem>? externalItems;

  /// Sources fully represented by [externalItems] (items of these sources
  /// that are absent from the list are treated as removed).
  final List<String> externalSources;

  /// Re-reads tags of unchanged files too (Settings > Rebuild library).
  final bool forceRescan;

  /// When non-empty, platform media items are limited to these folders
  /// (Android folder filters). Exclusions apply to platform items as well.
  final List<String> includeFilters;
}

class ScanProgress {
  const ScanProgress({
    required this.phase,
    this.filesSeen = 0,
    this.processed = 0,
    this.pending = 0,
    this.added = 0,
    this.updated = 0,
    this.currentPath,
  });
  final ScanPhase phase;
  final int filesSeen;
  final int processed;
  final int pending;
  final int added;
  final int updated;
  final String? currentPath;

  double? get fraction =>
      pending == 0 ? null : (processed / (processed + pending)).clamp(0.0, 1.0);
}

class ScanSummary {
  const ScanSummary({
    required this.scanId,
    required this.status,
    this.filesSeen = 0,
    this.added = 0,
    this.updated = 0,
    this.moved = 0,
    this.removed = 0,
    this.offline = 0,
    this.revived = 0,
    this.errors = 0,
    this.errorSample,
    this.elapsed = Duration.zero,
  });
  final int scanId;
  final String status; // completed | cancelled | failed
  final int filesSeen;
  final int added;
  final int updated;
  final int moved;
  final int removed;
  final int offline;
  final int revived;
  final int errors;
  final String? errorSample;
  final Duration elapsed;

  bool get changedLibrary =>
      added + updated + moved + removed + offline + revived > 0;
}
