import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:wheelhouse/database/database_opener.dart';
import 'package:wheelhouse/database/schema.dart';
import 'package:wheelhouse/library/music_app/music_app_import.dart';
import 'package:wheelhouse/library/scanner/scan_models.dart';

import '../support/test_library.dart';

void main() {
  late TestLibrary lib;
  late MusicAppImporter importer;
  late Map<String, int> ids; // file name -> track id
  late Map<String, String> paths; // file name -> indexed path

  setUp(() async {
    lib = await TestLibrary.create();
    lib.add('tagged.mp3', 'Artist/Album/one.mp3');
    lib.add('tagged.flac', 'Artist/Album/two.flac');
    lib.add('tagged.wav', 'Artist/Album/three.wav');
    await lib.scan();
    importer = MusicAppImporter(lib.db, clock: () => lib.clock);
    ids = {};
    paths = {};
    for (final r in lib.db.selectSync('SELECT id, path FROM tracks').iter) {
      final path = r.str('path');
      ids[p.basename(path)] = r.int_('id');
      paths[p.basename(path)] = path;
    }
  });
  tearDown(() => lib.dispose());

  int playCount(int id) => lib.db.selectSync('SELECT play_count FROM tracks WHERE id = ?', [id])[0].int_('play_count');
  int? lastPlayed(int id) => lib.db.selectSync('SELECT last_played FROM tracks WHERE id = ?', [id])[0].intOrNull('last_played');
  List<int> entries(String name) => [
        for (final r in lib.db.selectSync(
          'SELECT pt.track_id FROM playlist_tracks pt JOIN playlists pl ON pl.id = pt.playlist_id '
          'WHERE pl.name = ? ORDER BY pt.position',
          [name],
        ).iter)
          r.int_('track_id'),
      ];
  int count(String table) => lib.db.selectSync('SELECT COUNT(*) AS n FROM $table')[0].int_('n');

  MusicAppSnapshot snapshot({String mixName = 'Road Trip', int onePlays = 7, int twoRating = 80}) =>
      MusicAppSnapshot(
        tracks: [
          MusicAppTrack(id: 'A1', title: 'x', path: paths['one.mp3'], plays: onePlays, lastPlayed: 1600000000000, rating: 100),
          MusicAppTrack(id: 'B2', title: 'x', path: paths['two.flac'], rating: twoRating),
          MusicAppTrack(id: 'C3', title: 'x', path: paths['three.wav']),
          const MusicAppTrack(id: 'D4', title: 'Subscribed', protected: true, cloud: true),
          const MusicAppTrack(id: 'E5', title: 'Elsewhere', path: '/Volumes/Ext/Music/Band/Record/song.m4a'),
          const MusicAppTrack(id: 'F6', title: 'Elsewhere 2', path: '/Volumes/Ext/Music/Band/Other/b.m4a'),
        ],
        playlists: [
          const MusicAppPlaylist(id: 'F0', name: 'Trips', kind: MusicAppPlaylistKind.folder),
          MusicAppPlaylist(id: 'P1', name: mixName, kind: MusicAppPlaylistKind.regular, parent: 'F0',
              items: const ['C3', 'A1', 'D4', 'C3']),
          const MusicAppPlaylist(id: 'P2', name: 'Top Rated', kind: MusicAppPlaylistKind.smart, items: ['A1', 'B2']),
          const MusicAppPlaylist(id: 'P3', name: 'Cloud Only', kind: MusicAppPlaylistKind.regular, items: ['D4']),
        ],
        loved: const ['B2', 'D4'],
      );

  test('imports playlists, ratings, play counts and favourites matched by path', () async {
    final r = await importer.apply(snapshot());

    expect(r.musicSongs, 6);
    expect(r.matched, 3);
    expect(r.matchedByTags, 0);
    expect(r.unmatchedProtected, 1);
    expect(r.unmatchedNotIndexed, 2);
    expect(r.suggestedFolders, ['/Volumes/Ext/Music']);

    // Order and duplicates kept; unmatched entries dropped.
    expect(entries('Road Trip'), [ids['three.wav'], ids['one.mp3'], ids['three.wav']]);
    // Smart playlists arrive as a fixed list.
    expect(entries('Top Rated'), [ids['one.mp3'], ids['two.flac']]);
    expect(r.smartSnapshots, 1);
    // A playlist with no songs in the library and folders are not created.
    expect(r.playlistsCreated, 2);
    expect(r.playlistsSkipped, 1);
    expect(count('playlists'), 2);

    expect(await lib.userData.rating(ids['one.mp3']!), 5);
    expect(await lib.userData.rating(ids['two.flac']!), 4);
    expect(await lib.userData.rating(ids['three.wav']!), 0);
    expect(r.ratings, 2);

    expect(playCount(ids['one.mp3']!), 7);
    expect(lastPlayed(ids['one.mp3']!), 1600000000000);
    expect(await lib.userData.isFavorite(ids['two.flac']!), isTrue);
    expect(r.favorites, 1);
  });

  test('re-importing updates in place and never doubles counts', () async {
    await importer.apply(snapshot());
    // Wheelhouse-side activity between imports.
    await lib.userData.recordPlay(ids['one.mp3']!, listenedMs: 1000, completed: true); // 8 plays
    await lib.userData.setRating(ids['three.wav']!, 3);

    final r = await importer.apply(snapshot(mixName: 'Road Trip 2026', onePlays: 7, twoRating: 40));

    expect(r.playlistsCreated, 0);
    expect(r.playlistsUpdated, 2);
    expect(count('playlists'), 2);
    expect(entries('Road Trip'), isEmpty);
    expect(entries('Road Trip 2026'), [ids['three.wav'], ids['one.mp3'], ids['three.wav']]);
    expect(playCount(ids['one.mp3']!), 8, reason: 'MAX(8, 7), not 8 + 7');
    expect(lastPlayed(ids['one.mp3']!), lib.clock, reason: 'the later play wins');
    expect(await lib.userData.rating(ids['two.flac']!), 2, reason: 'Music rating replaces');
    expect(await lib.userData.rating(ids['three.wav']!), 3, reason: 'unrated in Music: kept');
    expect(count('favorites'), 1);
  });

  test('matches paths that differ in case or Unicode normalisation', () async {
    lib.add('tagged.ogg', 'Artist/Album/Café.ogg'); // NFC on disk
    await lib.scan();
    final nfc = lib.db.selectSync("SELECT id, path FROM tracks WHERE path LIKE '%.ogg'")[0];
    final nfd = nfc.str('path').replaceAll('é', 'é').toUpperCase();
    expect(nfd, isNot(nfc.str('path')));

    final r = await importer.apply(MusicAppSnapshot(
      tracks: [MusicAppTrack(id: 'X', title: 'x', path: nfd, rating: 60)],
    ));
    expect(r.matched, 1);
    expect(await lib.userData.rating(nfc.int_('id')), 3);
  });

  test('falls back to title, artist and length only when unambiguous', () async {
    final row = lib.db.selectSync('''
      SELECT t.id, t.title, a.name AS artist, t.duration_ms FROM tracks t
      JOIN artists a ON a.id = t.artist_id WHERE t.path LIKE '%two.flac' ''')[0];
    // Give one track a unique title so its tag key is unambiguous.
    lib.db.executeSync("UPDATE tracks SET title = 'Unique Song' WHERE id = ?", [row.int_('id')]);
    final secs = row.int_('duration_ms') / 1000;

    final r = await importer.apply(MusicAppSnapshot(tracks: [
      MusicAppTrack(
        id: 'M1',
        title: 'UNIQUE  song',
        artist: row.str('artist'),
        durationMs: ((secs + 1) * 1000).round(), // one second off
        path: '/Users/someone/Music/Moved/two.flac',
        rating: 20,
      ),
      // The other two fixtures share tags: ambiguous, so not matched.
      MusicAppTrack(
        id: 'M2',
        title: lib.db.selectSync("SELECT title FROM tracks WHERE path LIKE '%one.mp3'")[0].str('title'),
        artist: row.str('artist'),
        durationMs: row.int_('duration_ms'),
        path: '/Users/someone/Music/Moved/one.mp3',
      ),
    ]));
    expect(r.matched, 1);
    expect(r.matchedByTags, 1);
    expect(await lib.userData.rating(row.int_('id')), 1);
    expect(r.unmatchedNotIndexed, 1);
  });

  test('favourites from the scripting interface are added, merged with Loved', () async {
    final r = await importer.apply(MusicAppSnapshot(
      tracks: [
        MusicAppTrack(id: 'a1', title: 'x', path: paths['one.mp3']),
        MusicAppTrack(id: 'b2', title: 'x', path: paths['two.flac']),
        const MusicAppTrack(id: 'c3', title: 'cloud', protected: true),
      ],
      loved: const ['a1'],
      favorites: const ['a1', 'b2', 'c3'],
    ));
    expect(r.favorites, 2, reason: 'a1 counted once; c3 has no file');
    expect(await lib.userData.isFavorite(ids['one.mp3']!), isTrue);
    expect(await lib.userData.isFavorite(ids['two.flac']!), isTrue);
    expect(count('favorites'), 2);
  });

  test('songs without a file match their Music-library entry (Apple Music)', () async {
    // The Mac library source lists a subscription song as a Music-app entry.
    await lib.scan(external: const [
      ExternalMediaItem(uri: 'musicapp://library/806b7a856b60238', source: 'music_app', title: 'Subscribed'),
    ], externalSources: const ['music_app']);
    final entry = lib.db.selectSync("SELECT id, source FROM tracks WHERE uri LIKE 'musicapp://%'")[0];
    expect(entry.str('source'), 'music_app');

    final r = await importer.apply(MusicAppSnapshot(
      tracks: [
        MusicAppTrack(id: 'a1', title: 'x', path: paths['one.mp3']),
        const MusicAppTrack(id: '806b7a856b60238', title: 'Subscribed', protected: true, cloud: true, rating: 100),
      ],
      playlists: const [
        MusicAppPlaylist(id: 'P1', name: 'Mixed', kind: MusicAppPlaylistKind.regular, items: ['806b7a856b60238', 'a1']),
      ],
      favorites: const ['806b7a856b60238'],
    ));
    expect(r.matched, 2);
    expect(r.unmatchedProtected, 0);
    expect(entries('Mixed'), [entry.int_('id'), ids['one.mp3']]);
    expect(await lib.userData.rating(entry.int_('id')), 5);
    expect(await lib.userData.isFavorite(entry.int_('id')), isTrue);
  });

  test('duplicate playlist names get their folder name', () async {
    await importer.apply(MusicAppSnapshot(
      tracks: [MusicAppTrack(id: 'A', title: 'x', path: paths['one.mp3'])],
      playlists: const [
        MusicAppPlaylist(id: 'F1', name: 'Summer', kind: MusicAppPlaylistKind.folder),
        MusicAppPlaylist(id: 'F2', name: 'Winter', kind: MusicAppPlaylistKind.folder),
        MusicAppPlaylist(id: 'P1', name: 'Chill', kind: MusicAppPlaylistKind.regular, parent: 'F1', items: ['A']),
        MusicAppPlaylist(id: 'P2', name: 'Chill', kind: MusicAppPlaylistKind.regular, parent: 'F2', items: ['A']),
        MusicAppPlaylist(id: 'P3', name: 'Solo', kind: MusicAppPlaylistKind.regular, parent: 'F2', items: ['A']),
      ],
    ));
    final names = (await lib.playlists.all()).map((pl) => pl.name).toSet();
    expect(names, {'Chill (Summer)', 'Chill (Winter)', 'Solo'});
  });

  test('parses the platform channel payload', () {
    final snap = MusicAppSnapshot.fromMap({
      'tracks': [
        {'id': 'ff01', 'title': 'T', 'artist': 'A', 'path': '/m/t.mp3', 'durationMs': 1000, 'plays': 2,
          'lastPlayed': 5, 'rating': 60, 'protected': false, 'cloud': true},
      ],
      'playlists': [
        {'id': 'aa', 'name': 'F', 'kind': 'folder', 'items': <Object?>[]},
        {'id': 'bb', 'name': 'S', 'kind': 'smart', 'parent': 'aa', 'items': ['ff01']},
      ],
      'loved': ['ff01'],
      'favorites': ['ff01'],
      'favoritesError': 'denied',
    });
    final t = snap.tracks.single;
    expect((t.id, t.path, t.plays, t.lastPlayed, t.stars, t.cloud), ('ff01', '/m/t.mp3', 2, 5, 3, true));
    expect(snap.playlists.map((pl) => pl.kind), [MusicAppPlaylistKind.folder, MusicAppPlaylistKind.smart]);
    expect(snap.playlists.last.parent, 'aa');
    expect(snap.loved, ['ff01']);
    expect(snap.favorites, ['ff01']);
    expect(snap.favoritesError, 'denied');
  });

  test('a v1 database upgrades and keeps its playlists', () {
    final db = sqlite3.openInMemory();
    runMigrations(db, steps: migrations.take(1).toList());
    db.execute("INSERT INTO playlists (name, created_at, updated_at) VALUES ('Old', 1, 1)");
    runMigrations(db);
    expect(db.userVersion, latestSchemaVersion);
    expect(db.select('SELECT name, external_id FROM playlists').single.values, ['Old', null]);
    db.close();
  });
}
