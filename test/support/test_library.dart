import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:wheelhouse/data/models/library_models.dart';
import 'package:wheelhouse/data/repositories/folder_repository.dart';
import 'package:wheelhouse/data/repositories/library_repository.dart';
import 'package:wheelhouse/data/repositories/playlist_repository.dart';
import 'package:wheelhouse/data/repositories/user_data_repository.dart';
import 'package:wheelhouse/database/database_opener.dart';
import 'package:wheelhouse/database/direct_executor.dart';
import 'package:wheelhouse/library/artwork/artwork_store.dart';
import 'package:wheelhouse/library/scanner/scan_engine.dart';
import 'package:wheelhouse/library/scanner/scan_models.dart';

const fixtureDir = 'test/fixtures/audio';

/// A throwaway on-disk library: temp music folder + in-memory database.
class TestLibrary {
  TestLibrary._(this.root, this.music, this.db);

  final Directory root;
  final Directory music;
  final DirectSqlExecutor db;
  int clock = 1700000000000;

  late final folders = FolderRepository(db, clock: () => clock);
  late final library = LibraryRepository(db);
  late final playlists = PlaylistRepository(db, clock: () => clock);
  late final userData = UserDataRepository(db, clock: () => clock);
  late final artwork = ArtworkStore(Directory(p.join(root.path, 'artwork')));

  static Future<TestLibrary> create() async {
    final root = await Directory.systemTemp.createTemp('wheelhouse_test_');
    final music = Directory(p.join(root.path, 'Music'))..createSync();
    return TestLibrary._(root, music, DirectSqlExecutor(openLibraryDatabase(null)));
  }

  /// Copies a fixture into the music folder at [relative].
  File add(String fixture, String relative) {
    final dest = File(p.join(music.path, relative));
    dest.parent.createSync(recursive: true);
    return File(p.join(fixtureDir, fixture)).copySync(dest.path);
  }

  Future<ScanSummary> scan({
    List<String>? roots,
    List<String> exclusions = const [],
    bool hideDuplicates = true,
    CancellationToken? cancel,
    List<ExternalMediaItem>? external,
    List<String> externalSources = const [],
    int artworkLimit = 64 * 1024 * 1024,
  }) async {
    final rootIds = <ScanRoot>[];
    for (final r in roots ?? [music.path]) {
      final id = await folders.addRoot(r);
      rootIds.add(ScanRoot(folderId: id, path: r));
    }
    for (final e in exclusions) {
      await folders.addExclusion(e);
    }
    clock += 1000;
    return ScanEngine(db: db, artwork: artwork, clock: () => clock, batchSize: 3).run(
      ScanRequest(
        dbPath: null,
        artworkDir: artwork.directory.path,
        roots: rootIds,
        exclusions: exclusions,
        trigger: ScanTrigger.manual,
        hideDuplicates: hideDuplicates,
        artworkLimitBytes: artworkLimit,
        externalItems: external,
        externalSources: externalSources,
      ),
      cancel: cancel,
    );
  }

  Future<List<Track>> allTracks() async {
    final r = db.selectSync(
      'SELECT ${Track.selectColumns} FROM tracks t ${Track.trackJoins} ORDER BY t.id',
    );
    return [for (final row in r.iter) Track.fromRow(row)];
  }

  Future<void> dispose() async {
    await db.close();
    if (root.existsSync()) root.deleteSync(recursive: true);
  }
}
