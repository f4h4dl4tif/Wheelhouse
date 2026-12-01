import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../database/direct_executor.dart';

/// Content-addressed artwork files on disk with an LRU size limit.
///
/// Artwork is keyed by the SHA-1 of the image bytes, so an album whose tracks
/// all embed the same cover is stored exactly once. Platform-provided art
/// (Android MediaStore, Apple media library) uses lazy keys (`ms:…`, `ios:…`)
/// resolved on first display.
///
/// This class is synchronous and is used from the scanner isolate; the UI
/// side goes through `ArtworkRepository`.
class ArtworkStore {
  ArtworkStore(this.directory);

  final Directory directory;

  static String hashOf(Uint8List bytes) => sha1.convert(bytes).toString();

  static String extensionFor(String? mime, Uint8List bytes) {
    if (mime != null) {
      if (mime.contains('png')) return 'png';
      if (mime.contains('webp')) return 'webp';
      if (mime.contains('gif')) return 'gif';
      if (mime.contains('bmp')) return 'bmp';
    }
    if (bytes.length > 3 && bytes[0] == 0x89 && bytes[1] == 0x50) return 'png';
    return 'jpg';
  }

  /// Lazy keys may contain ':'; make them filesystem-safe.
  static String fileStem(String key) => key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  void ensureDirectory() {
    if (!directory.existsSync()) directory.createSync(recursive: true);
  }

  /// Stores [bytes] (if not already present) and records it in the cache
  /// table. Returns the artwork key.
  String store(
    DirectSqlExecutor db,
    Uint8List bytes,
    String? mime, {
    String? key,
    required int now,
  }) {
    final hash = key ?? hashOf(bytes);
    final fileName = '${fileStem(hash)}.${extensionFor(mime, bytes)}';
    final file = File(p.join(directory.path, fileName));
    if (!file.existsSync() || file.lengthSync() != bytes.length) {
      ensureDirectory();
      // Write-then-rename keeps readers from seeing partial files.
      final tmp = File('${file.path}.part');
      tmp.writeAsBytesSync(bytes, flush: false);
      tmp.renameSync(file.path);
    }
    db.executeSync(
      'INSERT INTO artwork_cache (hash, file_name, byte_size, last_access) VALUES (?, ?, ?, ?) '
      'ON CONFLICT(hash) DO UPDATE SET file_name = excluded.file_name, byte_size = excluded.byte_size',
      [hash, fileName, bytes.length, now],
    );
    return hash;
  }

  /// Evicts least-recently-used artwork until the cache is below 90% of
  /// [maxBytes]. Tracks keep their artwork key; evicted art is re-extracted
  /// from the audio file the next time it is displayed.
  int enforceLimit(DirectSqlExecutor db, int maxBytes) {
    final total = db.selectSync('SELECT COALESCE(SUM(byte_size), 0) AS n FROM artwork_cache')[0]
        .int_('n');
    if (total <= maxBytes) return 0;
    final target = (maxBytes * 0.9).floor();
    var running = total;
    var evicted = 0;
    final rows = db.selectSync('SELECT hash, file_name, byte_size FROM artwork_cache ORDER BY last_access');
    final victims = <String>[];
    for (final row in rows.iter) {
      if (running <= target) break;
      final file = File(p.join(directory.path, row.str('file_name')));
      try {
        if (file.existsSync()) file.deleteSync();
      } on FileSystemException {
        continue;
      }
      victims.add(row.str('hash'));
      running -= row.int_('byte_size');
      evicted++;
    }
    for (var i = 0; i < victims.length; i += 500) {
      final chunk = victims.sublist(i, (i + 500).clamp(0, victims.length));
      db.executeSync(
        'DELETE FROM artwork_cache WHERE hash IN (${List.filled(chunk.length, '?').join(',')})',
        chunk,
      );
    }
    return evicted;
  }

  /// Path of a cached file for [key], or null when not cached.
  String? cachedPath(DirectSqlExecutor db, String key) {
    final r = db.selectSync('SELECT file_name FROM artwork_cache WHERE hash = ?', [key]);
    if (r.isEmpty) return null;
    final path = p.join(directory.path, r[0].str('file_name'));
    return File(path).existsSync() ? path : null;
  }

  /// Removes every cached file (Settings > Storage > Clear artwork cache).
  void clear(DirectSqlExecutor db) {
    if (directory.existsSync()) {
      for (final f in directory.listSync()) {
        try {
          f.deleteSync(recursive: true);
        } on FileSystemException {
          // Ignore files we cannot delete; they are rewritten on demand.
        }
      }
    }
    db.executeSync('DELETE FROM artwork_cache');
  }
}
