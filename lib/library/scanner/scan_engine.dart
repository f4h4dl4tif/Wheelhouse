import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../data/library_maintenance.dart';
import '../../database/direct_executor.dart';
import '../artwork/artwork_store.dart';
import '../metadata/metadata_extractor.dart';
import '../metadata/track_metadata.dart';
import 'library_writer.dart';
import 'scan_models.dart';

/// Cooperative cancellation flag checked between files.
class CancellationToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class _Existing {
  _Existing(this.id, this.size, this.mtime, this.quickHash, this.isAvailable, this.path, this.source, this.uri);
  final String uri;
  final int id;
  final int size;
  final int mtime;
  final String? quickHash;
  final bool isAvailable;
  final String? path;
  final String source;
}

class _Pending {
  _Pending(this.file, this.size, this.mtime, this.folderId, this.existing);
  final File file;
  final int size;
  final int mtime;
  final int folderId;
  final _Existing? existing;
}

/// Incremental library scanner.
///
/// Unchanged files (same size and modification time) cost one `stat`. New and
/// changed files are parsed and written in batched transactions. Afterwards
/// the engine detects moves (re-linking user data), marks missing and
/// offline files unavailable without deleting them, and refreshes derived
/// state. Designed to run in a background isolate with its own connection.
class ScanEngine {
  ScanEngine({
    required this.db,
    required this.artwork,
    this.extractor = const MetadataExtractor(),
    int Function()? clock,
    this.batchSize = 200,
  }) : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final DirectSqlExecutor db;
  final ArtworkStore artwork;
  final MetadataExtractor extractor;
  final int batchSize;
  final int Function() _now;

  static const _skippedDirectoryNames = {
    '@eaDir', r'$RECYCLE.BIN', 'System Volume Information', 'lost+found', '#recycle',
  };

  Future<ScanSummary> run(
    ScanRequest request, {
    CancellationToken? cancel,
    void Function(ScanProgress)? onProgress,
    void Function()? onBatchCommitted,
  }) async {
    final token = cancel ?? CancellationToken();
    final stopwatch = Stopwatch()..start();
    final generation = _now();
    // A scan still marked running was interrupted (app quit or crashed).
    db.executeSync("UPDATE scan_history SET status = 'interrupted' WHERE status = 'running'");
    final scanId = db.executeSync(
      "INSERT INTO scan_history (started_at, status, trigger) VALUES (?, 'running', ?)",
      [generation, request.trigger.name],
    ).lastId;

    var filesSeen = 0, added = 0, updated = 0, moved = 0, removed = 0, offline = 0, revived = 0;
    var errors = 0;
    String? errorSample;
    void recordError(String message) {
      errors++;
      errorSample ??= message;
    }

    var lastProgress = DateTime.fromMillisecondsSinceEpoch(0);
    void progress(ScanPhase phase, {int pending = 0, int processed = 0, String? current, bool force = false}) {
      final now = DateTime.now();
      if (!force && now.difference(lastProgress).inMilliseconds < 120) return;
      lastProgress = now;
      onProgress?.call(ScanProgress(
        phase: phase,
        filesSeen: filesSeen,
        pending: pending,
        processed: processed,
        added: added,
        updated: updated,
        currentPath: current,
      ));
    }

    progress(ScanPhase.preparing, force: true);
    final writer = LibraryWriter(db);
    final existing = <String, _Existing>{};
    for (final row in db.selectSync(
      'SELECT id, uri, path, source, file_size, file_mtime, quick_hash, is_available FROM tracks',
    ).iter) {
      existing[row.str('uri')] = _Existing(
        row.int_('id'),
        row.int_('file_size'),
        row.int_('file_mtime'),
        row.strOrNull('quick_hash'),
        row.boolean('is_available'),
        row.strOrNull('path'),
        row.str('source'),
        row.str('uri'),
      );
    }

    final seen = <String>{};
    final insertedThisScan = <int, String>{}; // id -> quick hash
    final reviveIds = <int>[];
    final onlineRoots = <ScanRoot>[];
    final offlineRoots = <ScanRoot>[];
    final exclusions = [for (final e in request.exclusions) p.normalize(e)];
    bool isExcluded(String path) =>
        exclusions.any((e) => path == e || p.isWithin(e, path));

    // ------------------------------------------------------ discovery
    final pending = <_Pending>[];
    for (final root in request.roots) {
      if (token.isCancelled) break;
      final dir = Directory(root.path);
      bool reachable;
      try {
        reachable = dir.existsSync();
        if (reachable) dir.listSync().take(1).toList(); // permission probe
      } on FileSystemException catch (e) {
        reachable = false;
        recordError('Cannot open ${root.path}: ${e.message}');
      }
      db.executeSync('UPDATE folders SET is_available = ? WHERE id = ?', [if (reachable) 1 else 0, root.folderId]);
      if (!reachable) {
        offlineRoots.add(root);
        continue;
      }
      onlineRoots.add(root);

      final stack = <Directory>[dir];
      var sinceYield = 0;
      while (stack.isNotEmpty && !token.isCancelled) {
        final current = stack.removeLast();
        List<FileSystemEntity> children;
        try {
          children = current.listSync(followLinks: false);
        } on FileSystemException catch (e) {
          recordError('Cannot list ${current.path}: ${e.message}');
          continue;
        }
        for (final entity in children) {
          final name = p.basename(entity.path);
          if (name.startsWith('.')) continue; // hidden files, AppleDouble, .Trash
          if (entity is Directory) {
            if (_skippedDirectoryNames.contains(name) || isExcluded(entity.path)) continue;
            stack.add(entity);
            continue;
          }
          if (entity is! File || !isIndexedAudioFile(entity.path)) continue;
          if (isExcluded(entity.path)) continue;

          final uri = p.normalize(entity.path);
          if (!seen.add(uri)) continue;
          filesSeen++;
          FileStat stat;
          try {
            stat = entity.statSync();
          } on FileSystemException catch (e) {
            recordError('Cannot stat ${entity.path}: ${e.message}');
            continue;
          }
          final mtime = stat.modified.millisecondsSinceEpoch;
          final ex = existing[uri];
          final unchanged = ex != null && ex.size == stat.size && ex.mtime == mtime;
          if (unchanged && !request.forceRescan) {
            if (!ex.isAvailable) reviveIds.add(ex.id);
            continue;
          }
          pending.add(_Pending(entity, stat.size, mtime, root.folderId, ex));
          if (++sinceYield >= 250) {
            sinceYield = 0;
            progress(ScanPhase.discovering, pending: pending.length, current: current.path);
            await Future<void>.delayed(Duration.zero); // let cancel messages in
          }
        }
      }
    }

    // ------------------------------------------------------- indexing
    var processed = 0;
    for (var start = 0; start < pending.length && !token.isCancelled; start += batchSize) {
      final batch = pending.sublist(start, (start + batchSize).clamp(0, pending.length));
      final now = _now();
      db.transactionSync(() {
        for (final item in batch) {
          if (token.isCancelled) break;
          try {
            final meta = extractor.extract(item.file);
            if (meta.parseError != null) {
              recordError('Tags unreadable in ${item.file.path}');
            }
            String? artKey;
            final art = meta.artwork;
            if (art != null && art.isNotEmpty) {
              artKey = artwork.store(db, art, meta.artworkMime, now: now);
            }
            final hash = quickHash(item.file, item.size);
            final (id, inserted) = writer.upsert(
              TrackInput(
                uri: p.normalize(item.file.path),
                path: item.file.path,
                source: 'file',
                folderId: item.folderId,
                fileSize: item.size,
                fileMtime: item.mtime,
                quickHash: hash,
                artworkKey: artKey,
                metadata: meta,
              ),
              now: now,
              generation: generation,
              existingId: item.existing?.id,
            );
            if (inserted) {
              added++;
              if (hash != null) insertedThisScan[id] = hash;
            } else {
              updated++;
            }
          } catch (e) {
            recordError('Failed to index ${item.file.path}: $e');
          }
          processed++;
        }
      });
      onBatchCommitted?.call();
      progress(ScanPhase.indexing,
          pending: pending.length - processed, processed: processed, current: batch.last.file.path);
      await Future<void>.delayed(Duration.zero);
    }

    // --------------------------------------------- platform media items
    final filteredOut = <String>{};
    final filters = [for (final f in request.includeFilters) p.normalize(f)];
    bool passesFilters(ExternalMediaItem item) {
      final path = item.path;
      if (path == null) return filters.isEmpty;
      final normalized = p.normalize(path);
      if (isExcluded(normalized)) return false;
      return filters.isEmpty || filters.any((f) => normalized == f || p.isWithin(f, normalized));
    }

    final external = request.externalItems;
    if (external != null && !token.isCancelled) {
      final now = _now();
      for (var start = 0; start < external.length && !token.isCancelled; start += batchSize) {
        final batch = external.sublist(start, (start + batchSize).clamp(0, external.length));
        db.transactionSync(() {
          for (final item in batch) {
            if (!passesFilters(item)) {
              filteredOut.add(item.uri);
              continue;
            }
            if (!seen.add(item.uri)) continue;
            filesSeen++;
            final ex = existing[item.uri];
            final unchanged = ex != null && ex.size == item.size && ex.mtime == item.modifiedMs;
            if (unchanged && !request.forceRescan && item.unavailableReason == null) {
              if (!ex.isAvailable) reviveIds.add(ex.id);
              continue;
            }
            try {
              final (id, inserted) = _upsertExternal(writer, item, ex, now, generation);
              if (item.unavailableReason != null) {
                db.executeSync(
                  'UPDATE tracks SET is_available = 0, unavailable_reason = ? WHERE id = ?',
                  [item.unavailableReason, id],
                );
              }
              inserted ? added++ : updated++;
            } catch (e) {
              recordError('Failed to index ${item.uri}: $e');
            }
          }
        });
        onBatchCommitted?.call();
        progress(ScanPhase.indexing, processed: start + batch.length, pending: external.length - start - batch.length);
        await Future<void>.delayed(Duration.zero);
      }
    }

    if (token.isCancelled) {
      db.executeSync(
        "UPDATE scan_history SET status = 'cancelled', finished_at = ?, files_seen = ?, added = ?, updated = ?, errors = ?, error_sample = ? WHERE id = ?",
        [_now(), filesSeen, added, updated, errors, errorSample, scanId],
      );
      // Keep what was indexed visible even after a cancel.
      db.batchSync(refreshDerivedState(hideDuplicates: request.hideDuplicates));
      return ScanSummary(
        scanId: scanId,
        status: 'cancelled',
        filesSeen: filesSeen,
        added: added,
        updated: updated,
        errors: errors,
        errorSample: errorSample,
        elapsed: stopwatch.elapsed,
      );
    }

    // ----------------------------------------------------- finalising
    progress(ScanPhase.finalizing, force: true);
    final now = _now();
    db.transactionSync(() {
      // Files that reappeared unchanged (drive reconnected, file restored).
      for (final id in reviveIds) {
        db.executeSync(
          'UPDATE tracks SET is_available = 1, unavailable_reason = NULL, missing_since = NULL WHERE id = ?',
          [id],
        );
      }
      revived = reviveIds.length;

      bool underRoot(String? path, List<ScanRoot> roots) =>
          path != null && roots.any((r) => p.isWithin(r.path, path));

      final missing = <_Existing>[];
      for (final entry in existing.entries) {
        if (seen.contains(entry.key)) continue;
        final ex = entry.value;
        if (ex.source == 'file') {
          if (underRoot(ex.path, offlineRoots)) {
            if (ex.isAvailable) {
              db.executeSync(
                "UPDATE tracks SET is_available = 0, unavailable_reason = 'volume_offline' WHERE id = ?",
                [ex.id],
              );
              offline++;
            }
          } else if (underRoot(ex.path, onlineRoots) || isExcluded(ex.path ?? '')) {
            missing.add(ex);
          } else if (!request.roots.any((r) => underRoot(ex.path, [r])) &&
              request.roots.isNotEmpty &&
              !_isUnderAnyRoot(ex.path)) {
            // Belonged to a root that no longer exists in the folder list.
            missing.add(ex);
          }
        } else if (request.externalSources.contains(ex.source)) {
          missing.add(ex);
        }
      }

      // Move detection: a missing file whose fingerprint matches a file added
      // in this scan was moved/renamed; keep the old row and its user data.
      final byHash = <String, int>{};
      insertedThisScan.forEach((id, hash) => byHash.putIfAbsent(hash, () => id));
      for (final ex in missing) {
        final newId = ex.quickHash == null ? null : byHash.remove(ex.quickHash);
        if (newId != null) {
          writer.relinkMoved(oldId: ex.id, newId: newId);
          moved++;
          added--;
        } else if (ex.isAvailable) {
          final excluded =
              filteredOut.contains(ex.uri) || (ex.path != null && isExcluded(p.normalize(ex.path!)));
          db.executeSync(
            'UPDATE tracks SET is_available = 0, unavailable_reason = ?, missing_since = COALESCE(missing_since, ?) WHERE id = ?',
            [excluded ? 'excluded' : 'missing', now, ex.id],
          );
          removed++;
        }
      }

      for (final root in onlineRoots) {
        db.executeSync('UPDATE folders SET last_scanned_at = ? WHERE id = ?', [now, root.folderId]);
      }
    });

    db.batchSync(refreshDerivedState(hideDuplicates: request.hideDuplicates));
    try {
      artwork.enforceLimit(db, request.artworkLimitBytes);
    } catch (e) {
      recordError('Artwork cache maintenance failed: $e');
    }
    db.executeSync(
      "UPDATE scan_history SET status = 'completed', finished_at = ?, files_seen = ?, added = ?, updated = ?, moved = ?, removed = ?, offline = ?, errors = ?, error_sample = ? WHERE id = ?",
      [_now(), filesSeen, added, updated, moved, removed, offline, errors, errorSample, scanId],
    );
    // Keep the scan history bounded.
    db.executeSync(
      'DELETE FROM scan_history WHERE id NOT IN (SELECT id FROM scan_history ORDER BY id DESC LIMIT 50)',
    );
    progress(ScanPhase.done, force: true);
    return ScanSummary(
      scanId: scanId,
      status: 'completed',
      filesSeen: filesSeen,
      added: added,
      updated: updated,
      moved: moved,
      removed: removed,
      offline: offline,
      revived: revived,
      errors: errors,
      errorSample: errorSample,
      elapsed: stopwatch.elapsed,
    );
  }

  late final List<String> _allRootPaths = [
    for (final row in db.selectSync('SELECT path FROM folders WHERE excluded = 0').iter) row.str('path'),
  ];

  bool _isUnderAnyRoot(String? path) =>
      path != null && _allRootPaths.any((r) => p.isWithin(r, path));

  (int, bool) _upsertExternal(LibraryWriter writer, ExternalMediaItem item, _Existing? ex, int now, int generation) {
    TrackMetadata meta;
    String? artKey = item.artworkKey;
    final path = item.path;
    // Prefer reading tags from the file itself when the platform lets us: it
    // yields composer, album artist, disc numbers and embedded artwork.
    if (path != null && File(path).existsSync()) {
      try {
        final parsed = extractor.extract(File(path));
        if (parsed.parseError == null) {
          meta = parsed;
          final art = parsed.artwork;
          if (art != null && art.isNotEmpty) {
            artKey = artwork.store(db, art, parsed.artworkMime, now: now);
          }
          return writer.upsert(
            _externalInput(item, meta, artKey),
            now: now,
            generation: generation,
            existingId: ex?.id,
          );
        }
      } on FileSystemException {
        // Fall back to platform metadata below.
      }
    }
    meta = TrackMetadata(
      title: item.title,
      artist: item.artist,
      album: item.album,
      albumArtist: item.albumArtist,
      genre: item.genre,
      composer: item.composer,
      trackNumber: item.trackNumber,
      discNumber: item.discNumber,
      year: item.year,
      duration: Duration(milliseconds: item.durationMs),
      bitrateKbps: item.bitrateKbps,
      codec: _codecFromMime(item.mime),
      format: _formatFromMime(item.mime, path),
    );
    return writer.upsert(_externalInput(item, meta, artKey),
        now: now, generation: generation, existingId: ex?.id);
  }

  TrackInput _externalInput(ExternalMediaItem item, TrackMetadata meta, String? artKey) => TrackInput(
        uri: item.uri,
        path: item.path,
        source: item.source,
        fileSize: item.size,
        fileMtime: item.modifiedMs,
        quickHash: null,
        artworkKey: artKey,
        metadata: meta,
      );

  static String? _codecFromMime(String? mime) => switch (mime) {
        'audio/mpeg' => 'mp3',
        'audio/mp4' || 'audio/aac' || 'audio/x-m4a' || 'audio/m4a' => 'aac',
        'audio/flac' || 'audio/x-flac' => 'flac',
        'audio/x-wav' || 'audio/wav' || 'audio/aiff' || 'audio/x-aiff' => 'pcm',
        'audio/ogg' || 'application/ogg' => 'vorbis',
        'audio/opus' => 'opus',
        _ => null,
      };

  static String? _formatFromMime(String? mime, String? path) {
    if (path != null) {
      final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
      if (ext.isNotEmpty) return ext;
    }
    return switch (mime) {
      'audio/mpeg' => 'mp3',
      'audio/flac' || 'audio/x-flac' => 'flac',
      'audio/x-wav' || 'audio/wav' => 'wav',
      'audio/ogg' => 'ogg',
      _ => 'm4a',
    };
  }

  /// Content fingerprint: SHA-1 over the size and three 4 KiB samples from
  /// the audio body (25/50/75%). Reads ~12 KiB per file regardless of size,
  /// which keeps duplicate/move detection affordable for 100k+ files.
  static String? quickHash(File file, int size) {
    try {
      final raf = file.openSync();
      try {
        final builder = BytesBuilder(copy: false)
          ..add(Uint8List(8)..buffer.asByteData().setInt64(0, size));
        if (size <= 64 * 1024) {
          builder.add(raf.readSync(size));
        } else {
          for (final fraction in const [0.25, 0.5, 0.75]) {
            raf.setPositionSync((size * fraction).floor());
            builder.add(raf.readSync(4096));
          }
        }
        return sha1.convert(builder.takeBytes()).toString();
      } finally {
        raf.closeSync();
      }
    } on FileSystemException {
      return null;
    }
  }
}
