import 'package:flutter_test/flutter_test.dart';
import 'package:wheelhouse/core/text.dart';
import 'package:wheelhouse/data/models/library_models.dart';
import 'package:wheelhouse/data/queries.dart';
import 'package:wheelhouse/database/sql_executor.dart';
import 'package:wheelhouse/library/metadata/track_metadata.dart';
import 'package:wheelhouse/library/scanner/library_writer.dart';

import '../support/test_library.dart';

/// Seeds [n] synthetic tracks directly through the writer.
void seed(TestLibrary lib, int n, {int albums = 10, int artists = 5}) {
  final writer = LibraryWriter(lib.db);
  lib.db.transactionSync(() {
    for (var i = 0; i < n; i++) {
      writer.upsert(
        TrackInput(
          uri: '/music/$i.mp3',
          path: '/music/$i.mp3',
          source: 'file',
          fileSize: 1000 + i,
          fileMtime: i,
          quickHash: 'h$i',
          metadata: TrackMetadata(
            title: 'Song ${i.toString().padLeft(5, '0')}',
            artist: 'Artist ${i % artists}',
            album: 'Album ${i % albums}',
            genre: i.isEven ? 'Rock' : 'Jazz',
            composer: i % 3 == 0 ? 'Composer' : null,
            trackNumber: i ~/ albums + 1,
            duration: Duration(seconds: 120 + i % 60),
            year: 1990 + i % 30,
          ),
        ),
        now: 1000 + i,
        generation: 1,
      );
    }
  });
}

void main() {
  late TestLibrary lib;
  setUp(() async => lib = await TestLibrary.create());
  tearDown(() async => lib.dispose());

  group('library browsing', () {
    test('counts and pages are consistent', () async {
      seed(lib, 250);
      await lib.library.refreshDerived(hideDuplicates: true);
      expect(await lib.library.count(const AllSongsQuery()), 250);
      final page1 = await lib.library.page(const AllSongsQuery(), 0, 100);
      final page3 = await lib.library.page(const AllSongsQuery(), 200, 100);
      expect(page1, hasLength(100));
      expect(page3, hasLength(50));
      expect(page1.first.title, 'Song 00000');
      final ids = await lib.library.ids(const AllSongsQuery());
      expect(ids, hasLength(250));
      expect(ids.first, page1.first.id);

      expect(await lib.library.artistCount(), 5);
      expect(await lib.library.albumCount(), 10);
      expect(await lib.library.genreCount(), 2);
      expect(await lib.library.composerCount(), 1);
      final artists = await lib.library.artists(0, 50);
      expect(artists.first.name, 'Artist 0');
      expect(artists.first.count, 50);
    });

    test('artist → albums → tracks honours grouping mode', () async {
      seed(lib, 40);
      await lib.library.refreshDerived(hideDuplicates: true);
      final artist = (await lib.library.artists(0, 10)).first;
      final albums = await lib.library.albums(0, 50, artistId: artist.id);
      expect(albums, isNotEmpty);
      final tracks = await lib.library.page(ArtistTracksQuery(artist.id), 0, 100);
      expect(tracks.every((t) => t.artist == artist.name), isTrue);
      lib.library.grouping = ArtistGrouping.trackArtist;
      expect(await lib.library.count(ArtistTracksQuery(artist.id)), tracks.length);
    });

    test('capped lists respect their limit while paging', () async {
      seed(lib, 30);
      await lib.library.refreshDerived(hideDuplicates: true);
      const q = RecentlyAddedQuery(limit: 25);
      expect(await lib.library.count(q), 25);
      expect(await lib.library.page(q, 20, 10), hasLength(5));
      expect(await lib.library.page(q, 25, 10), isEmpty);
      final first = (await lib.library.page(q, 0, 1)).single;
      expect(first.title, 'Song 00029'); // newest first
    });

    test('full-text search with prefixes and diacritics', () async {
      seed(lib, 20);
      final writer = LibraryWriter(lib.db);
      writer.upsert(
        TrackInput(
          uri: '/x/bjork.flac',
          source: 'file',
          metadata: TrackMetadata(title: 'Jóga', artist: 'Björk', album: 'Homogenic'),
        ),
        now: 1,
        generation: 1,
      );
      await lib.library.refreshDerived(hideDuplicates: true);
      expect(await lib.library.count(const SearchQuery('bjo')), 1);
      expect(await lib.library.count(const SearchQuery('joga homo')), 1);
      expect(await lib.library.count(const SearchQuery('song 0001')), 10);
      expect(await lib.library.count(const SearchQuery('"')), 0);
    });

    test('stats and format breakdown', () async {
      seed(lib, 12);
      await lib.library.refreshDerived(hideDuplicates: true);
      final stats = await lib.library.stats();
      expect(stats.songs, 12);
      expect(stats.totalDuration.inSeconds, greaterThan(12 * 120 - 1));
    });

    test('100k track library stays fast for paging and counts', () async {
      seed(lib, 100000, albums: 8000, artists: 3000);
      final sw = Stopwatch()..start();
      await lib.library.refreshDerived(hideDuplicates: true);
      final refreshMs = sw.elapsedMilliseconds;
      sw.reset();
      final count = await lib.library.count(const AllSongsQuery());
      final deepPage = await lib.library.page(const AllSongsQuery(), 90000, 60);
      final artistsPage = await lib.library.artists(2500, 60);
      final albumTracks = await lib.library.page(const AlbumTracksQuery(4000), 0, 60);
      final browseMs = sw.elapsedMilliseconds;
      expect(count, 100000);
      expect(deepPage, hasLength(60));
      expect(artistsPage, hasLength(60));
      expect(albumTracks, isNotEmpty);
      // Generous bounds for CI machines; typical results are far lower.
      expect(refreshMs, lessThan(8000), reason: 'refresh took $refreshMs ms');
      expect(browseMs, lessThan(1500), reason: 'browse took $browseMs ms');
      // ignore: avoid_print
      print('100k: derived refresh $refreshMs ms, browse queries $browseMs ms');
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('playlists', () {
    test('create, add, reorder, remove, rename, delete', () async {
      seed(lib, 5);
      await lib.library.refreshDerived(hideDuplicates: true);
      final ids = await lib.library.ids(const AllSongsQuery());
      final pl = await lib.playlists.create('  Mix  ');
      await lib.playlists.addTracks(pl, [ids[0], ids[1], ids[2], ids[0]]);
      Future<List<int>> order() async =>
          [for (final t in await lib.library.page(PlaylistTracksQuery(pl), 0, 50)) t.id];
      expect(await order(), [ids[0], ids[1], ids[2], ids[0]]);

      await lib.playlists.move(pl, 0, 2);
      expect(await order(), [ids[1], ids[2], ids[0], ids[0]]);
      await lib.playlists.removeAt(pl, 3);
      expect(await order(), [ids[1], ids[2], ids[0]]);
      await lib.playlists.rename(pl, 'Renamed');
      final all = await lib.playlists.all();
      expect(all.single.name, 'Renamed');
      expect(all.single.trackCount, 3);
      await lib.playlists.delete(pl);
      expect(await lib.playlists.all(), isEmpty);
      expect(lib.db.selectSync('SELECT COUNT(*) AS n FROM playlist_tracks')[0].int_('n'), 0);
    });

    test('empty names are rejected', () {
      expect(() => lib.playlists.create('   '), throwsArgumentError);
    });

    test('smart playlists compile safely and filter correctly', () async {
      seed(lib, 60);
      await lib.library.refreshDerived(hideDuplicates: true);
      final ids = await lib.library.ids(const AllSongsQuery());
      await lib.userData.setRating(ids[0], 5);
      await lib.userData.setRating(ids[1], 4);
      await lib.userData.setRating(ids[2], 2);

      final rules = SmartRules(rules: const [
        SmartRule(SmartField.rating, SmartOperator.greaterThan, 3),
        SmartRule(SmartField.genre, SmartOperator.isEqual, 'rock'),
      ]);
      final id = await lib.playlists.createSmart('Top Rock', rules);
      final p = (await lib.playlists.byId(id))!;
      expect(p.kind, PlaylistKind.smart);
      final q = lib.playlists.queryFor(p);
      expect(await lib.library.count(q), 1); // ids[0] is Rock (even); ids[1] is Jazz

      // Injection attempts stay parameters.
      final evil = SmartRules(rules: const [
        SmartRule(SmartField.title, SmartOperator.contains, "'; DROP TABLE tracks; --"),
      ]);
      expect(await lib.library.count(SmartPlaylistQuery(1, evil)), 0);
      expect(await lib.library.count(const AllSongsQuery()), 60);

      // Invalid operator/field combos are rejected at save time.
      expect(
        () => lib.playlists.createSmart('bad', SmartRules(rules: const [
          SmartRule(SmartField.year, SmartOperator.contains, 'x'),
        ])),
        throwsArgumentError,
      );
      // JSON round-trip.
      expect(SmartRules.fromJson(rules.toJson()), rules);
    });
  });

  group('user data', () {
    test('ratings, favourites, plays and history', () async {
      seed(lib, 3);
      await lib.library.refreshDerived(hideDuplicates: true);
      final id = (await lib.library.ids(const AllSongsQuery())).first;
      await lib.userData.setRating(id, 3);
      expect(await lib.userData.rating(id), 3);
      await lib.userData.setRating(id, 0);
      expect(await lib.userData.rating(id), 0);
      expect(() => lib.userData.setRating(id, 6), throwsRangeError);

      expect(await lib.userData.toggleFavorite(id), isTrue);
      expect(await lib.library.count(const FavoritesQuery()), 1);
      expect(await lib.userData.toggleFavorite(id), isFalse);

      lib.clock = 5000;
      await lib.userData.recordPlay(id, listenedMs: 60000, completed: true);
      await lib.userData.recordPlay(id, listenedMs: 60000, completed: true);
      final t = (await lib.library.track(id))!;
      expect(t.playCount, 2);
      expect(t.lastPlayed, 5000);
      expect(await lib.library.count(const MostPlayedQuery()), 1);
      expect(await lib.library.count(const RecentlyPlayedQuery()), 1);
      expect(await lib.userData.historyCount(), 2);
      await lib.userData.clearHistory();
      expect(await lib.library.count(const MostPlayedQuery()), 0);
    });
  });

  group('folders', () {
    test('nested roots are absorbed and duplicates prevented', () async {
      final a = await lib.folders.addRoot('/Volumes/SSD/Music/Jazz');
      final b = await lib.folders.addRoot('/Volumes/SSD/Music');
      expect(a, isNot(b));
      final roots = (await lib.folders.all()).where((f) => !f.excluded).toList();
      expect(roots.single.path, '/Volumes/SSD/Music');
      expect(await lib.folders.addRoot('/Volumes/SSD/Music/Rock'), b);
    });
  });

  group('text', () {
    test('sort keys ignore articles and case, digits after letters', () {
      final names = ['The Zombies', 'abba', '10cc', 'Ägypten', 'Beatles, The', 'a-ha'];
      names.sort((x, y) => sortKey(x).compareTo(sortKey(y)));
      expect(names, ['a-ha', 'abba', 'Ägypten', 'Beatles, The', 'The Zombies', '10cc']);
      expect(indexLetter('The Who'), 'W');
      expect(indexLetter('2Pac'), '#');
      expect(identityKey('  BJÖRK '), 'bjork');
    });
  });

  test('QueryResult row accessors', () {
    final r = QueryResult(['a', 'b'], [
      [1, 'x'],
    ]);
    expect(r[0].int_('a'), 1);
    expect(r[0].str('b'), 'x');
    expect(() => r[0]['zzz'], throwsArgumentError);
  });
}
