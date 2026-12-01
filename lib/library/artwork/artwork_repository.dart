import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../core/logging.dart';
import '../../data/models/library_models.dart';
import '../../data/repositories/library_repository.dart';
import '../../database/sql_executor.dart';
import '../metadata/metadata_extractor.dart';
import 'artwork_store.dart';

/// Resolves artwork keys to image files for the UI and media sessions.
///
/// * Cached files are returned immediately (LRU access time is recorded in
///   batches to avoid a write per image).
/// * Evicted embedded art is re-extracted from the audio file on a
///   background isolate and re-cached.
/// * Lazy platform keys (`ms:`, `ios:`, `mac:`) are fetched from native code once.
class ArtworkRepository {
  ArtworkRepository({
    required this.db,
    required this.library,
    required this.directory,
    this.platformArtwork,
  });

  final SqlExecutor db;
  final LibraryRepository library;
  final Directory directory;
  final Future<Uint8List?> Function(String key)? platformArtwork;

  final _log = AppLog.get('artwork');
  final LinkedHashMap<String, String?> _memory = LinkedHashMap();
  final Map<String, Future<String?>> _inflight = {};
  final Set<String> _touched = {};
  Timer? _touchTimer;

  static const _memoryEntries = 800;

  Future<String?> resolvePath(String key) {
    if (_memory.containsKey(key)) {
      final path = _memory.remove(key);
      _memory[key] = path; // refresh LRU position
      if (path != null) _touch(key);
      return Future.value(path);
    }
    return _inflight[key] ??= _resolve(key).whenComplete(() => _inflight.remove(key));
  }

  void _remember(String key, String? path) {
    _memory[key] = path;
    while (_memory.length > _memoryEntries) {
      _memory.remove(_memory.keys.first);
    }
  }

  Future<String?> _resolve(String key) async {
    try {
      final r = await db.select('SELECT file_name FROM artwork_cache WHERE hash = ?', [key]);
      if (!r.isEmpty) {
        final path = p.join(directory.path, r[0].str('file_name'));
        if (await File(path).exists()) {
          _remember(key, path);
          _touch(key);
          return path;
        }
      }
      final bytes = await _recover(key);
      if (bytes == null || bytes.isEmpty) {
        _remember(key, null);
        return null;
      }
      final path = await _write(key, bytes);
      _remember(key, path);
      return path;
    } catch (e) {
      _log.fine('Artwork $key unavailable: $e');
      return null;
    }
  }

  Future<Uint8List?> _recover(String key) async {
    if (key.startsWith('ms:') || key.startsWith('ios:') || key.startsWith('mac:')) {
      return platformArtwork?.call(key);
    }
    final Track? t = await library.trackWithArtwork(key);
    final path = t?.path;
    if (t == null || path == null || t.source != TrackSource.file) return null;
    return Isolate.run(() {
      final meta = const MetadataExtractor().extract(File(path));
      return meta.artwork;
    });
  }

  Future<String> _write(String key, Uint8List bytes) async {
    if (!await directory.exists()) await directory.create(recursive: true);
    final name = '${ArtworkStore.fileStem(key)}.${ArtworkStore.extensionFor(null, bytes)}';
    final file = File(p.join(directory.path, name));
    final tmp = File('${file.path}.part');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
    await db.execute(
      'INSERT INTO artwork_cache (hash, file_name, byte_size, last_access) VALUES (?, ?, ?, ?) '
      'ON CONFLICT(hash) DO UPDATE SET file_name = excluded.file_name, byte_size = excluded.byte_size, '
      'last_access = excluded.last_access',
      [key, name, bytes.length, DateTime.now().millisecondsSinceEpoch],
    );
    return file.path;
  }

  void _touch(String key) {
    _touched.add(key);
    _touchTimer ??= Timer(const Duration(seconds: 5), _flushTouches);
  }

  Future<void> _flushTouches() async {
    _touchTimer = null;
    if (_touched.isEmpty) return;
    final keys = _touched.toList();
    _touched.clear();
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      await db.batch([
        for (var i = 0; i < keys.length; i += 500)
          SqlCommand(
            'UPDATE artwork_cache SET last_access = ? WHERE hash IN '
            '(${List.filled((keys.length - i).clamp(0, 500), '?').join(',')})',
            [now, ...keys.sublist(i, (i + 500).clamp(0, keys.length))],
          ),
      ]);
    } catch (e) {
      _log.fine('Could not record artwork access: $e');
    }
  }

  Future<({int files, int bytes})> usage() async {
    final r = await db.select('SELECT COUNT(*) AS n, COALESCE(SUM(byte_size), 0) AS b FROM artwork_cache');
    return (files: r[0].int_('n'), bytes: r[0].int_('b'));
  }

  /// Clears the on-disk cache; art is re-extracted lazily as it is viewed.
  Future<void> clear() async {
    _memory.clear();
    await db.execute('DELETE FROM artwork_cache');
    if (await directory.exists()) {
      await for (final f in directory.list()) {
        try {
          await f.delete(recursive: true);
        } on FileSystemException {
          // Ignore; files are rewritten on demand.
        }
      }
    }
  }

  void dispose() {
    _touchTimer?.cancel();
    unawaited(_flushTouches());
  }
}
