import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../database/sql_executor.dart';
import '../models/library_models.dart';

/// Library roots and exclusion rules, plus scan history.
class FolderRepository {
  FolderRepository(this._db, {int Function()? clock})
      : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final SqlExecutor _db;
  final int Function() _now;

  Future<List<LibraryFolder>> all() async {
    final r = await _db.select(
      'SELECT * FROM folders ORDER BY excluded, display_name COLLATE NOCASE',
    );
    return [for (final row in r.iter) LibraryFolder.fromRow(row)];
  }

  /// Adds (or re-enables) a root. Returns its id.
  ///
  /// Adding a folder that lies inside an existing root is a no-op returning
  /// the parent's id, so files are never indexed twice.
  Future<int> addRoot(
    String path, {
    FolderKind kind = FolderKind.user,
    Uint8List? bookmark,
    String? platformUri,
    String? displayName,
  }) async {
    final normalized = p.normalize(path);
    for (final f in await all()) {
      if (f.excluded) continue;
      if (f.path == normalized || p.isWithin(f.path, normalized)) {
        if (bookmark != null && f.path == normalized) {
          await _db.execute('UPDATE folders SET bookmark = ? WHERE id = ?', [bookmark, f.id]);
        }
        return f.id;
      }
    }
    final r = await _db.execute(
      'INSERT INTO folders (path, display_name, kind, bookmark, platform_uri, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(path) DO UPDATE SET excluded = 0, bookmark = COALESCE(excluded.bookmark, folders.bookmark)',
      [
        normalized,
        displayName ?? _displayName(normalized),
        kind.dbValue,
        bookmark,
        platformUri,
        _now(),
      ],
    );
    if (r.lastId != 0) {
      // Absorb roots nested inside the new one.
      await _db.execute(
        "DELETE FROM folders WHERE excluded = 0 AND path LIKE ? ESCAPE '\\' AND path <> ?",
        ['${_escape(normalized)}${p.separator}%', normalized],
      );
    }
    final id = await _db.select('SELECT id FROM folders WHERE path = ?', [normalized]);
    return id[0].int_('id');
  }

  /// Adds an exclusion rule: the subtree is skipped and its tracks removed on
  /// the next scan.
  Future<void> addExclusion(String path) => _db.execute(
        'INSERT INTO folders (path, display_name, kind, excluded, created_at) VALUES (?, ?, ?, 1, ?) '
        'ON CONFLICT(path) DO UPDATE SET excluded = 1',
        [p.normalize(path), _displayName(path), FolderKind.user.dbValue, _now()],
      );

  /// Removes a root or exclusion. Tracks under a removed root are deleted
  /// (with their ratings/playlist entries) since the folder is no longer part
  /// of the library.
  Future<void> remove(int folderId) async {
    await _db.batch([
      SqlCommand(
        'DELETE FROM tracks_fts WHERE rowid IN (SELECT id FROM tracks WHERE folder_id = ?)',
        [folderId],
      ),
      SqlCommand('DELETE FROM tracks WHERE folder_id = ?', [folderId]),
      SqlCommand('DELETE FROM folders WHERE id = ?', [folderId]),
    ]);
  }

  Future<void> updateBookmark(int folderId, Uint8List bookmark) =>
      _db.execute('UPDATE folders SET bookmark = ? WHERE id = ?', [bookmark, folderId]);

  /// Moves a root and the paths of everything indexed under it, keeping
  /// track ids (and so ratings, playlists and history). Used when iOS moves
  /// the app's container on reinstall/update and the Documents root's
  /// absolute path changes.
  Future<void> relocateRoot(int folderId, String oldPath, String newPath) async {
    final from = p.normalize(oldPath);
    final to = p.normalize(newPath);
    if (from == to) return;
    final pattern = '${from.replaceAll(r'\\', r'\\\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}/%';
    await _db.batch([
      SqlCommand('UPDATE folders SET path = ?, display_name = ? WHERE id = ?', [to, _displayName(to), folderId]),
      SqlCommand(
        "UPDATE tracks SET path = ? || substr(path, ?) WHERE path LIKE ? ESCAPE '\\'",
        [to, from.length + 1, pattern],
      ),
      SqlCommand(
        "UPDATE tracks SET uri = ? || substr(uri, ?) WHERE uri LIKE ? ESCAPE '\\'",
        [to, from.length + 1, pattern],
      ),
    ]);
  }

  Future<bool> hasAnyRoot() async {
    final r = await _db.select('SELECT 1 FROM folders WHERE excluded = 0 LIMIT 1');
    return !r.isEmpty;
  }

  Future<List<ScanRecord>> scanHistory({int limit = 20}) async {
    final r = await _db.select(
      'SELECT * FROM scan_history ORDER BY started_at DESC LIMIT ?',
      [limit],
    );
    return [for (final row in r.iter) ScanRecord.fromRow(row)];
  }

  static String _displayName(String path) {
    final base = p.basename(path);
    return base.isEmpty ? path : base;
  }

  static String _escape(String v) =>
      v.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');
}
