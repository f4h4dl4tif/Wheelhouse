import 'package:sqlite3/sqlite3.dart';

import 'schema.dart';

/// Opens a connection with Wheelhouse's pragmas and migrates it.
///
/// Synchronous on purpose: it runs inside worker isolates (database and
/// scanner), never on the UI isolate.
Database openLibraryDatabase(String? path, {bool migrate = true}) {
  final db = path == null ? sqlite3.openInMemory() : sqlite3.open(path);
  configureConnection(db, inMemory: path == null);
  if (migrate) runMigrations(db);
  return db;
}

void configureConnection(Database db, {bool inMemory = false}) {
  if (!inMemory) {
    // WAL lets the UI read while the scanner writes in its own isolate.
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = NORMAL');
  }
  db.execute('PRAGMA foreign_keys = ON');
  db.execute('PRAGMA busy_timeout = 8000');
  db.execute('PRAGMA temp_store = MEMORY');
  db.execute('PRAGMA cache_size = -16000'); // ~16 MB page cache per connection
}

/// Applies pending [migrations]. Each step is atomic.
void runMigrations(Database db, {List<Migration>? steps}) {
  final all = steps ?? migrations;
  final current = db.userVersion;
  for (final migration in all) {
    if (migration.version <= current) continue;
    db.execute('BEGIN IMMEDIATE');
    try {
      for (final sql in migration.statements) {
        db.execute(sql);
      }
      db.userVersion = migration.version;
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }
}
