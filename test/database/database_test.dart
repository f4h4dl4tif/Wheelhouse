import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:wheelhouse/data/models/app_settings.dart';
import 'package:wheelhouse/data/queries.dart';
import 'package:wheelhouse/data/repositories/settings_repository.dart';
import 'package:wheelhouse/database/database_opener.dart';
import 'package:wheelhouse/database/direct_executor.dart';
import 'package:wheelhouse/database/isolate_executor.dart';
import 'package:wheelhouse/database/schema.dart';
import 'package:wheelhouse/database/sql_executor.dart';

void main() {
  group('migrations', () {
    test('fresh database reaches the latest version with all tables', () {
      final db = openLibraryDatabase(null);
      expect(db.userVersion, latestSchemaVersion);
      final tables = db
          .select("SELECT name FROM sqlite_master WHERE type IN ('table') ORDER BY name")
          .map((r) => r['name'] as String)
          .toSet();
      for (final t in [
        'tracks', 'artists', 'albums', 'genres', 'composers', 'playlists', 'playlist_tracks',
        'playback_history', 'favorites', 'ratings', 'folders', 'scan_history', 'app_settings',
        'artwork_cache', 'tracks_fts',
      ]) {
        expect(tables, contains(t));
      }
      db.close();
    });

    test('running migrations twice is a no-op', () {
      final db = openLibraryDatabase(null);
      runMigrations(db);
      expect(db.userVersion, latestSchemaVersion);
      db.close();
    });

    test('a failing migration rolls back and keeps the previous version', () {
      final db = sqlite3.openInMemory();
      runMigrations(db, steps: const [Migration(1, ['CREATE TABLE a (x INTEGER)'])]);
      expect(
        () => runMigrations(db, steps: const [
          Migration(1, ['CREATE TABLE a (x INTEGER)']),
          Migration(2, ['CREATE TABLE b (y INTEGER)', 'THIS IS NOT SQL']),
        ]),
        throwsA(isA<SqliteException>()),
      );
      expect(db.userVersion, 1);
      final hasB = db.select("SELECT 1 FROM sqlite_master WHERE name = 'b'").isNotEmpty;
      expect(hasB, isFalse);
      db.close();
    });

    test('query planner uses indexes for hot browse queries', () {
      final db = openLibraryDatabase(null);
      String plan(String sql) =>
          db.select('EXPLAIN QUERY PLAN $sql').map((r) => r['detail']).join(' | ');
      expect(plan('SELECT id FROM tracks WHERE hidden = 0 ORDER BY title_sort LIMIT 50 OFFSET 100'),
          contains('idx_tracks_title'));
      expect(plan('SELECT id FROM tracks WHERE album_id = 3 ORDER BY disc_no, track_no'),
          contains('idx_tracks_album'));
      expect(plan('SELECT id FROM artists WHERE album_artist_track_count > 0 ORDER BY sort_name'),
          contains('idx_artists_sort'));
      db.close();
    });
  });

  group('executors', () {
    test('batch is atomic', () async {
      final exec = DirectSqlExecutor(openLibraryDatabase(null));
      await expectLater(
        exec.batch(const [
          SqlCommand("INSERT INTO app_settings (key, value) VALUES ('a', '1')"),
          SqlCommand("INSERT INTO app_settings (key, value) VALUES ('a', '2')"), // PK violation
        ]),
        throwsA(isA<SqliteException>()),
      );
      expect((await exec.select('SELECT * FROM app_settings')).isEmpty, isTrue);
      await exec.close();
    });

    test('isolate executor round-trips queries, batches and errors', () async {
      final dir = await Directory.systemTemp.createTemp('wh_db_');
      final exec = await IsolateSqlExecutor.spawn(p.join(dir.path, 'lib.db'));
      final settings = SettingsRepository(exec);
      await settings.save(const AppSettings(themeId: 'gen2', wheelSensitivity: 0.8));
      final loaded = await settings.load();
      expect(loaded.themeId, 'gen2');
      expect(loaded.wheelSensitivity, 0.8);

      await exec.batch([
        for (var i = 0; i < 50; i++) SqlCommand('INSERT INTO app_settings VALUES (?, ?)', ['k$i', '$i']),
      ]);
      final n = await exec.select('SELECT COUNT(*) AS n FROM app_settings');
      expect(n[0].int_('n'), 51);

      await expectLater(exec.select('SELECT * FROM nope'), throwsA(isA<DatabaseException>()));
      // The isolate keeps serving after an error.
      expect((await exec.select('SELECT 1 AS one'))[0].int_('one'), 1);
      await exec.close();
      dir.deleteSync(recursive: true);
    });
  });

  group('settings', () {
    test('decoding tolerates garbage and unknown values', () {
      expect(AppSettings.decode('not json').themeId, const AppSettings().themeId);
      final s = AppSettings.decode('{"themeId":"gen7","repeat":"bogus","volume":4,"artistGrouping":"trackArtist"}');
      expect(s.themeId, 'gen7');
      expect(s.repeat, RepeatMode.off);
      expect(s.volume, 1.0);
      expect(s.artistGrouping, ArtistGrouping.trackArtist);
    });

    test('round trip', () {
      const s = AppSettings(themeId: 'modern', shuffle: true, repeat: RepeatMode.one, equalizerGains: [1, -2]);
      final back = AppSettings.decode(s.encode());
      expect(back.toJson(), s.toJson());
    });
  });
}
