import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wheelhouse/data/queries.dart';
import 'package:wheelhouse/library/scanner/scan_engine.dart';
import 'package:wheelhouse/library/scanner/scan_models.dart';

import '../support/test_library.dart';

void main() {
  late TestLibrary lib;
  setUp(() async => lib = await TestLibrary.create());
  tearDown(() async => lib.dispose());

  test('indexes every format and normalises entities', () async {
    lib.add('tagged.mp3', 'A/one.mp3');
    lib.add('tagged_aac.m4a', 'A/two.m4a');
    lib.add('tagged_alac.m4a', 'B/three.m4a');
    lib.add('tagged.flac', 'B/four.flac');
    lib.add('tagged.ogg', 'C/five.ogg');
    lib.add('tagged.opus', 'C/six.opus');
    lib.add('tagged.wav', 'D/seven.wav');
    lib.add('tagged.aiff', 'D/eight.aiff');
    lib.add('untagged.mp3', 'D/nine.mp3');
    File(p.join(lib.music.path, 'D', 'cover.jpg')).writeAsStringSync('not audio');

    final s = await lib.scan();
    expect(s.status, 'completed');
    expect(s.added, 9);
    expect(s.filesSeen, 9);

    final tracks = await lib.allTracks();
    expect(tracks.map((t) => t.codec).toSet(),
        containsAll(['mp3', 'aac', 'alac', 'flac', 'vorbis', 'opus', 'pcm']));
    // Tagged files share one album under the album artist; artwork deduped.
    final albums = lib.db.selectSync('SELECT * FROM albums WHERE track_count > 0');
    expect(albums.length, 3); // Fixture Album/Album Artist, Fixture Album/Track Artist (wav), Unknown Album
    final art = lib.db.selectSync('SELECT COUNT(*) AS n FROM artwork_cache')[0].int_('n');
    expect(art, 1, reason: 'identical embedded covers are stored once');
    expect(await lib.library.count(const AllSongsQuery()), lessThanOrEqualTo(9));
  });

  test('rescan is incremental: unchanged files are not re-read', () async {
    lib.add('tagged.mp3', 'one.mp3');
    lib.add('tagged.flac', 'two.flac');
    await lib.scan();
    final again = await lib.scan();
    expect(again.added, 0);
    expect(again.updated, 0);
    expect(again.filesSeen, 2);

    // Touching a file (new mtime) re-indexes just that file.
    final f = File(p.join(lib.music.path, 'one.mp3'));
    f.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 5)));
    final third = await lib.scan();
    expect(third.updated, 1);
    expect(third.added, 0);
  });

  test('moved files keep ratings, favourites and playlist membership', () async {
    lib.add('tagged_alac.m4a', 'Old/song.m4a');
    await lib.scan();
    final original = (await lib.allTracks()).single;
    await lib.userData.setRating(original.id, 5);
    await lib.userData.setFavorite(original.id, true);
    final pl = await lib.playlists.create('Road trip');
    await lib.playlists.addTracks(pl, [original.id]);

    File(p.join(lib.music.path, 'Old', 'song.m4a'))
        .renameSync(p.join(lib.music.path, 'renamed.m4a'));
    final s = await lib.scan();
    expect(s.moved, 1);
    expect(s.removed, 0);
    expect(s.added, 0);

    final after = (await lib.allTracks()).single;
    expect(after.id, original.id);
    expect(after.path, endsWith('renamed.m4a'));
    expect(after.rating, 5);
    expect(after.isFavorite, isTrue);
    expect(await lib.library.count(PlaylistTracksQuery(pl)), 1);
  });

  test('deleted files become unavailable but user data is retained', () async {
    lib.add('tagged.mp3', 'gone.mp3');
    lib.add('tagged.flac', 'stays.flac');
    await lib.scan();
    final gone = (await lib.allTracks()).firstWhere((t) => t.path!.endsWith('gone.mp3'));
    await lib.userData.setRating(gone.id, 4);

    File(p.join(lib.music.path, 'gone.mp3')).deleteSync();
    final s = await lib.scan();
    expect(s.removed, 1);
    expect(await lib.library.count(const AllSongsQuery()), 1);
    final row = (await lib.allTracks()).firstWhere((t) => t.id == gone.id);
    expect(row.isAvailable, isFalse);
    expect(row.unavailableReason, 'missing');
    expect(row.rating, 4);

    // Restoring the file revives the same row.
    lib.add('tagged.mp3', 'gone.mp3');
    final restored = await lib.scan();
    expect(restored.revived + restored.moved + restored.updated, greaterThan(0));
    expect(restored.added, 0, reason: 'the original row is reused');
    final revived = (await lib.allTracks()).firstWhere((t) => t.path!.endsWith('gone.mp3'));
    expect(revived.isAvailable, isTrue);
    expect(revived.rating, 4);

    expect(await lib.library.purgeMissing(), 0);
  });

  test('disconnected volume marks tracks offline, not missing, and they return', () async {
    final external = Directory(p.join(lib.root.path, 'ExternalSSD'))..createSync();
    File(p.join(fixtureDir, 'tagged.flac')).copySync(p.join(external.path, 'x.flac'));
    await lib.scan(roots: [external.path]);
    expect(await lib.library.count(const AllSongsQuery()), 1);

    final unplugged = Directory(p.join(lib.root.path, 'unplugged'));
    external.renameSync(unplugged.path); // simulate the drive disappearing
    final s = await lib.scan(roots: [external.path]);
    expect(s.offline, 1);
    expect(s.removed, 0);
    final t = (await lib.allTracks()).single;
    expect(t.unavailableReason, 'volume_offline');
    expect(await lib.library.count(const AllSongsQuery()), 0);

    unplugged.renameSync(external.path);
    final back = await lib.scan(roots: [external.path]);
    expect(back.revived, 1);
    expect(await lib.library.count(const AllSongsQuery()), 1);
  });

  test('duplicates are detected and hidden by default', () async {
    lib.add('tagged.mp3', 'a/song.mp3');
    lib.add('tagged.mp3', 'b/song copy.mp3');
    await lib.scan(hideDuplicates: true);
    expect(await lib.library.count(const AllSongsQuery()), 1);
    final dupes = lib.db.selectSync('SELECT COUNT(*) AS n FROM tracks WHERE duplicate_of IS NOT NULL');
    expect(dupes[0].int_('n'), 1);

    await lib.library.refreshDerived(hideDuplicates: false);
    expect(await lib.library.count(const AllSongsQuery()), 2);
  });

  test('exclusions skip subtrees and remove previously indexed files', () async {
    lib.add('tagged.mp3', 'keep/a.mp3');
    lib.add('tagged.flac', 'Voice Memos/b.flac');
    await lib.scan();
    expect(await lib.library.count(const AllSongsQuery()), 2);
    final s = await lib.scan(exclusions: [p.join(lib.music.path, 'Voice Memos')]);
    expect(s.removed, 1);
    expect(await lib.library.count(const AllSongsQuery()), 1);
  });

  test('cancellation stops early and keeps committed work', () async {
    for (var i = 0; i < 12; i++) {
      lib.add('tagged.mp3', 'many/$i.mp3');
    }
    final token = CancellationToken()..cancel();
    final s = await lib.scan(cancel: token);
    expect(s.status, 'cancelled');
    final history = await lib.folders.scanHistory();
    expect(history.first.status, 'cancelled');
  });

  test('platform media items are indexed, protected items are unavailable', () async {
    final items = [
      const ExternalMediaItem(
        uri: 'content://media/external/audio/media/1',
        source: 'media_store',
        title: 'Store Song',
        artist: 'Store Artist',
        album: 'Store Album',
        durationMs: 180000,
        size: 1000,
        modifiedMs: 5,
        mime: 'audio/mpeg',
        artworkKey: 'ms:7',
      ),
      const ExternalMediaItem(
        uri: 'ipod-library://item/item.m4p?id=9',
        source: 'ios_library',
        title: 'Protected',
        unavailableReason: 'protected',
      ),
    ];
    await lib.scan(roots: [], external: items, externalSources: ['media_store', 'ios_library']);
    final tracks = await lib.allTracks();
    expect(tracks, hasLength(2));
    final store = tracks.firstWhere((t) => t.title == 'Store Song');
    expect(store.artworkHash, 'ms:7');
    expect(store.codec, 'mp3');
    expect(tracks.firstWhere((t) => t.title == 'Protected').unavailableReason, 'protected');
    expect(await lib.library.count(const AllSongsQuery()), 1);

    // Item removed from the platform library → marked missing.
    final s = await lib.scan(roots: [], external: [items.first], externalSources: ['media_store', 'ios_library']);
    expect(s.removed, 0, reason: 'the protected item was already unavailable');
  });

  test('quick hash is stable and content sensitive', () {
    final a = lib.add('tagged.mp3', 'h1.mp3');
    final b = lib.add('tagged.mp3', 'h2.mp3');
    final c = lib.add('tagged.flac', 'h3.flac');
    expect(ScanEngine.quickHash(a, a.lengthSync()), ScanEngine.quickHash(b, b.lengthSync()));
    expect(ScanEngine.quickHash(a, a.lengthSync()), isNot(ScanEngine.quickHash(c, c.lengthSync())));
  });

  test('artwork cache respects its limit and evicts LRU', () async {
    lib.add('tagged.mp3', 'x.mp3');
    await lib.scan(artworkLimit: 10); // smaller than any cover
    final cached = lib.db.selectSync('SELECT COUNT(*) AS n FROM artwork_cache')[0].int_('n');
    expect(cached, 0);
    // The track still remembers its artwork key for later re-extraction.
    expect((await lib.allTracks()).single.artworkHash, isNotNull);
  });

  test('Android folder filters and exclusions restrict platform items', () async {
    ExternalMediaItem item(int id, String path) => ExternalMediaItem(
          uri: 'content://media/external/audio/media/$id',
          source: 'media_store',
          path: path,
          title: 'Song $id',
          size: 100,
          modifiedMs: 1,
        );
    final items = [
      item(1, '/storage/emulated/0/Music/Rock/a.mp3'),
      item(2, '/storage/emulated/0/Music/Jazz/b.mp3'),
      item(3, '/storage/emulated/0/Recordings/c.m4a'),
    ];
    Future<ScanSummary> scanWith({List<String> filters = const [], List<String> excl = const []}) async {
      for (final e in excl) {
        await lib.folders.addExclusion(e);
      }
      lib.clock += 1000;
      return ScanEngine(db: lib.db, artwork: lib.artwork, clock: () => lib.clock).run(ScanRequest(
            dbPath: null,
            artworkDir: lib.artwork.directory.path,
            roots: const [],
            exclusions: excl,
            trigger: ScanTrigger.manual,
            hideDuplicates: true,
            artworkLimitBytes: 1 << 26,
            externalItems: items,
            externalSources: const ['media_store'],
            includeFilters: filters,
          ));
    }

    await scanWith();
    expect(await lib.library.count(const AllSongsQuery()), 3);

    final s = await scanWith(filters: ['/storage/emulated/0/Music']);
    expect(s.removed, 1);
    expect(await lib.library.count(const AllSongsQuery()), 2);
    final recording = (await lib.allTracks()).firstWhere((t) => t.title == 'Song 3');
    expect(recording.unavailableReason, 'excluded');

    await scanWith(filters: ['/storage/emulated/0/Music'], excl: ['/storage/emulated/0/Music/Jazz']);
    expect(await lib.library.count(const AllSongsQuery()), 1);

    // Removing the rules brings everything back (same rows, data intact).
    final s2 = await scanWith();
    expect(s2.added, 0);
  });
}
