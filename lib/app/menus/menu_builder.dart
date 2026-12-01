import 'dart:async';

import '../../core/format.dart';
import '../../core/text.dart';
import '../../data/models/library_models.dart';
import '../../data/queries.dart';
import '../../navigation/extra_screens.dart';
import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import '../../navigation/wheel_navigator.dart';
import '../../themes/profiles.dart';
import '../../themes/theme_profile.dart';
import '../services.dart';
import 'playlist_menus.dart';
import 'settings_menus.dart';

/// Builds every menu. Menu *structure* follows the active [ThemeProfile];
/// the actions behind each item are shared across all generations.
class MenuBuilder {
  MenuBuilder(this.s, this.navigator);

  final AppServices s;
  final WheelNavigator Function() navigator;

  late final playlists = PlaylistMenus(this);
  late final settings = SettingsMenus(this);

  /// The profile whose menu structure is currently built.
  ThemeProfile profile = gen5;

  void push(WheelScreen screen) => navigator().push(screen);

  // ------------------------------------------------------------------ root

  WheelScreen root(ThemeProfile p) {
    profile = p;
    final source = _RootSource(this, p);
    return ListScreen(
      title: p.rootTitle,
      source: source,
      splitArtwork: p.splitScreenRoot,
      onSelect: (screen, i, row) => _openRoot(row?.payload as RootItem?),
    );
  }

  List<MenuRow> rootRows(ThemeProfile p) {
    final hasTrack = s.playback.state.value.hasTrack;
    return [
      for (final item in p.rootItems)
        if (item != RootItem.nowPlaying || hasTrack)
          switch (item) {
            RootItem.music => MenuRow(p.musicTitle, trailing: RowTrailing.chevron, payload: item),
            RootItem.playlists => MenuRow('Playlists', trailing: RowTrailing.chevron, payload: item),
            RootItem.coverFlow => MenuRow('Cover Flow', trailing: RowTrailing.chevron, payload: item),
            RootItem.search => MenuRow('Search', trailing: RowTrailing.chevron, payload: item),
            RootItem.extras => MenuRow('Extras', trailing: RowTrailing.chevron, payload: item),
            RootItem.settings => MenuRow('Settings', trailing: RowTrailing.chevron, payload: item),
            RootItem.shuffleSongs => MenuRow('Shuffle Songs', payload: item),
            RootItem.nowPlaying => MenuRow('Now Playing', trailing: RowTrailing.chevron, payload: item),
            RootItem.backlight => MenuRow('Backlight', value: s.backlight.forcedOff ? 'Off' : 'On', payload: item),
            RootItem.about => MenuRow('About', trailing: RowTrailing.chevron, payload: item),
          },
    ];
  }

  void _openRoot(RootItem? item) {
    switch (item) {
      case null:
        return;
      case RootItem.music:
        push(musicMenu());
      case RootItem.playlists:
        push(playlists.menu());
      case RootItem.coverFlow:
        push(coverFlow());
      case RootItem.search:
        push(search());
      case RootItem.extras:
        push(extras());
      case RootItem.settings:
        push(settings.menu());
      case RootItem.shuffleSongs:
        unawaited(_shuffleAll());
      case RootItem.nowPlaying:
        showNowPlaying();
      case RootItem.backlight:
        s.backlight.toggleForced();
        navigator().root.changed();
      case RootItem.about:
        push(settings.about());
    }
  }

  Future<void> _shuffleAll() async {
    if (await s.library.count(const AllSongsQuery()) == 0) {
      s.showToast('No songs yet');
      return;
    }
    await s.playback.shuffleAll();
    showNowPlaying();
  }

  // ----------------------------------------------------------- Now Playing

  NowPlayingScreen nowPlaying() => NowPlayingScreen(
        allowRating: profile.nowPlayingRating,
        onVolume: (steps) => unawaited(s.playback.setVolume(s.playback.state.value.volume + steps * 0.025)),
        onScrub: (steps) => unawaited(s.playback.seekRelative(Duration(milliseconds: steps * 2000))),
        onRate: (stars) => unawaited(s.playback.setRating(stars)),
        onHold: () {
          final t = s.playback.state.value.track;
          if (t != null) push(trackOptions(t));
        },
      );

  void showNowPlaying() {
    if (!s.playback.state.value.hasTrack) return;
    navigator().showSingleton<NowPlayingScreen>(nowPlaying);
  }

  // ------------------------------------------------------------------ music

  WheelScreen musicMenu() {
    final p = profile;
    return ListScreen(
      title: p.musicTitle,
      source: StaticListSource([
        for (final item in p.musicItems)
          switch (item) {
            MusicItem.coverFlow => MenuRow('Cover Flow', trailing: RowTrailing.chevron, payload: item),
            MusicItem.playlists => MenuRow('Playlists', trailing: RowTrailing.chevron, payload: item),
            MusicItem.artists => MenuRow('Artists', trailing: RowTrailing.chevron, payload: item),
            MusicItem.albums => MenuRow('Albums', trailing: RowTrailing.chevron, payload: item),
            MusicItem.songs => MenuRow('Songs', trailing: RowTrailing.chevron, payload: item),
            MusicItem.genres => MenuRow('Genres', trailing: RowTrailing.chevron, payload: item),
            MusicItem.composers => MenuRow('Composers', trailing: RowTrailing.chevron, payload: item),
            MusicItem.search => MenuRow('Search', trailing: RowTrailing.chevron, payload: item),
          },
      ]),
      onSelect: (screen, i, row) {
        switch (row?.payload as MusicItem?) {
          case MusicItem.coverFlow:
            push(coverFlow());
          case MusicItem.playlists:
            push(playlists.menu());
          case MusicItem.artists:
            push(artists());
          case MusicItem.albums:
            push(albums());
          case MusicItem.songs:
            push(tracks('Songs', const AllSongsQuery(), shufflePrefix: true));
          case MusicItem.genres:
            push(genres());
          case MusicItem.composers:
            push(composers());
          case MusicItem.search:
            push(search());
          case null:
            break;
        }
      },
    );
  }

  WheelScreen artists() {
    final paged = PagedListSource<NamedEntry>(
      counter: s.library.artistCount,
      loader: s.library.artists,
      toRow: (a, i) => MenuRow(a.name, trailing: RowTrailing.chevron, sortLetter: indexLetter(a.name), payload: a),
      letterIndex: (letter) => _letterIndex('artists', 'sort_name',
          s.library.grouping == ArtistGrouping.albumArtist ? 'album_artist_track_count > 0' : 'track_count > 0', letter),
    );
    return ListScreen(
      title: 'Artists',
      source: CompositeListSource(const [MenuRow('All', trailing: RowTrailing.chevron)], paged),
      emptyMessage: 'No artists',
      onSelect: (screen, i, row) {
        final a = row?.payload as NamedEntry?;
        push(a == null ? albums() : artistAlbums(a));
      },
    );
  }

  WheelScreen artistAlbums(NamedEntry artist) {
    final paged = PagedListSource<AlbumEntry>(
      counter: () => s.library.albumCount(artistId: artist.id),
      loader: (o, l) => s.library.albums(o, l, artistId: artist.id),
      toRow: (a, i) => MenuRow(a.title,
          detail: a.year?.toString(), artworkKey: a.artworkHash, trailing: RowTrailing.chevron, payload: a),
    );
    return ListScreen(
      title: artist.name,
      source: CompositeListSource(const [MenuRow('All Songs', trailing: RowTrailing.chevron)], paged),
      onSelect: (screen, i, row) {
        final album = row?.payload as AlbumEntry?;
        push(album == null
            ? tracks(artist.name, ArtistTracksQuery(artist.id))
            : tracks(album.title, ArtistTracksQuery(artist.id, albumId: album.id)));
      },
      onHold: (screen, i, row) {
        final album = row?.payload as AlbumEntry?;
        push(collectionOptions(
          album?.title ?? artist.name,
          album == null ? ArtistTracksQuery(artist.id) : AlbumTracksQuery(album.id),
        ));
      },
    );
  }

  WheelScreen albums() {
    final paged = PagedListSource<AlbumEntry>(
      counter: s.library.albumCount,
      loader: (o, l) => s.library.albums(o, l),
      toRow: (a, i) => MenuRow(a.title,
          detail: a.artist, artworkKey: a.artworkHash, sortLetter: indexLetter(a.title),
          trailing: RowTrailing.chevron, payload: a),
      letterIndex: (letter) => _letterIndex('albums', 'sort_title', 'track_count > 0', letter),
    );
    return ListScreen(
      title: 'Albums',
      source: paged,
      emptyMessage: 'No albums',
      twoLine: profile.twoLineSongs,
      onSelect: (screen, i, row) {
        final a = row?.payload as AlbumEntry?;
        if (a != null) push(tracks(a.title, AlbumTracksQuery(a.id)));
      },
      onHold: (screen, i, row) {
        final a = row?.payload as AlbumEntry?;
        if (a != null) push(collectionOptions(a.title, AlbumTracksQuery(a.id)));
      },
    );
  }

  WheelScreen genres() => _namedList(
        'Genres',
        s.library.genreCount,
        s.library.genres,
        (g) => GenreTracksQuery(g.id),
        letterTable: 'genres',
      );

  WheelScreen composers() => _namedList(
        'Composers',
        s.library.composerCount,
        s.library.composers,
        (c) => ComposerTracksQuery(c.id),
        letterTable: 'composers',
      );

  WheelScreen _namedList(
    String title,
    Future<int> Function() counter,
    Future<List<NamedEntry>> Function(int, int) loader,
    TrackListQuery Function(NamedEntry) query, {
    required String letterTable,
  }) {
    return ListScreen(
      title: title,
      emptyMessage: 'No ${title.toLowerCase()}',
      source: PagedListSource<NamedEntry>(
        counter: counter,
        loader: loader,
        toRow: (e, i) => MenuRow(e.name,
            trailing: RowTrailing.chevron, sortLetter: indexLetter(e.name), value: '${e.count}', payload: e),
        letterIndex: (letter) => _letterIndex(letterTable, 'sort_name', 'track_count > 0', letter),
      ),
      onSelect: (screen, i, row) {
        final e = row?.payload as NamedEntry?;
        if (e != null) push(tracks(e.name, query(e)));
      },
      onHold: (screen, i, row) {
        final e = row?.payload as NamedEntry?;
        if (e != null) push(collectionOptions(e.name, query(e)));
      },
    );
  }

  /// Index of the first row at or after [letter] in a sorted entity table.
  Future<int?> _letterIndex(String table, String sortColumn, String where, String letter) async {
    final key = sortKey(letter);
    final r = await s.db.select('SELECT COUNT(*) AS n FROM $table WHERE $where AND $sortColumn < ?', [key]);
    return r[0].int_('n');
  }

  /// A song list over any query. Selecting plays from that position and
  /// shows Now Playing; holding Select opens track options.
  ListScreen tracks(
    String title,
    TrackListQuery query, {
    bool shufflePrefix = false,
    List<MenuRow> extraPrefix = const [],
    RowAction? onHoldOverride,
  }) {
    final paged = PagedListSource<Track>(
      counter: () => s.library.count(query),
      loader: (o, l) => s.library.page(query, o, l),
      toRow: (t, i) => MenuRow(
        t.title,
        detail: t.artist,
        artworkKey: t.artworkHash,
        sortLetter: indexLetter(t.title),
        payload: t,
      ),
      letterIndex: query is AllSongsQuery
          ? (letter) async {
              final r = await s.db.select(
                'SELECT COUNT(*) AS n FROM tracks WHERE hidden = 0 AND title_sort < ?',
                [sortKey(letter)],
              );
              return r[0].int_('n');
            }
          : null,
    );
    final prefix = [
      if (shufflePrefix) const MenuRow('Shuffle Songs', payload: _ShuffleMarker()),
      ...extraPrefix,
    ];
    final ListSource source = prefix.isEmpty ? paged : CompositeListSource(prefix, paged);
    return ListScreen(
      title: title,
      source: source,
      emptyMessage: 'No songs',
      twoLine: profile.twoLineSongs,
      onSelect: (screen, i, row) async {
        final payload = row?.payload;
        if (payload is _ShuffleMarker) {
          await s.playback.playQuery(query, shuffle: true);
          showNowPlaying();
          return;
        }
        if (payload is MenuAction) {
          await payload.run();
          return;
        }
        if (payload is! Track) return;
        await s.playback.playQuery(query, startIndex: i - prefix.length);
        showNowPlaying();
      },
      onHold: onHoldOverride ??
          (screen, i, row) {
            final t = row?.payload;
            if (t is Track) push(trackOptions(t));
          },
    );
  }

  // ----------------------------------------------------------- options

  /// Context options for one track (hold Select).
  WheelScreen trackOptions(Track t, {List<MenuRow> extra = const []}) {
    return ListScreen(
      title: t.title,
      source: AsyncListSource(() async {
        final fresh = await s.library.track(t.id) ?? t;
        return [
          MenuRow('Play Next', payload: MenuAction(() async {
            await s.playback.playNext([t.id]);
            s.showToast('Playing next');
            navigator().pop();
          })),
          MenuRow('Add to Up Next', payload: MenuAction(() async {
            await s.playback.addToQueue([t.id]);
            s.showToast('Added to Up Next');
            navigator().pop();
          })),
          MenuRow('Add to Playlist', trailing: RowTrailing.chevron, payload: MenuAction(() async {
            push(playlists.chooser([t.id]));
          })),
          MenuRow(fresh.isFavorite ? 'Remove Favorite' : 'Add to Favorites', payload: MenuAction(() async {
            final bool fav;
            if (s.playback.state.value.track?.id == t.id) {
              await s.playback.toggleFavorite(); // keeps Now Playing in sync
              fav = s.playback.state.value.track?.isFavorite ?? false;
            } else {
              fav = await s.userData.toggleFavorite(t.id);
            }
            s.showToast(fav ? 'Added to Favorites' : 'Removed from Favorites');
            navigator().pop();
          })),
          MenuRow('Rating', value: _stars(fresh.rating), trailing: RowTrailing.chevron,
              payload: MenuAction(() async => push(ratingPicker(fresh)))),
          MenuRow('Go to Album', trailing: RowTrailing.chevron, payload: MenuAction(() async {
            push(tracks(fresh.album, AlbumTracksQuery(fresh.albumId)));
          })),
          MenuRow('Go to Artist', trailing: RowTrailing.chevron, payload: MenuAction(() async {
            final id = s.library.grouping == ArtistGrouping.albumArtist ? null : fresh.artistId;
            push(artistAlbums(NamedEntry(id: id ?? await _albumArtistId(fresh), name: fresh.albumArtist)));
          })),
          ...extra,
          MenuRow('Song Info', trailing: RowTrailing.chevron, payload: MenuAction(() async => push(trackInfo(fresh)))),
        ];
      }),
      onSelect: _runAction,
    );
  }

  Future<int> _albumArtistId(Track t) async {
    final r = await s.db.select('SELECT album_artist_id FROM tracks WHERE id = ?', [t.id]);
    return r[0].int_('album_artist_id');
  }

  /// Options for albums/artists/genres/playlists (hold Select).
  WheelScreen collectionOptions(String title, TrackListQuery query, {List<MenuRow> extra = const []}) {
    return ListScreen(
      title: title,
      source: StaticListSource([
        MenuRow('Play', payload: MenuAction(() async {
          await s.playback.playQuery(query, shuffle: false);
          showNowPlaying();
        })),
        MenuRow('Shuffle', payload: MenuAction(() async {
          await s.playback.playQuery(query, shuffle: true);
          showNowPlaying();
        })),
        MenuRow('Play Next', payload: MenuAction(() async {
          await s.playback.playNext(await s.library.ids(query));
          s.showToast('Playing next');
          navigator().pop();
        })),
        MenuRow('Add to Up Next', payload: MenuAction(() async {
          await s.playback.addToQueue(await s.library.ids(query));
          s.showToast('Added to Up Next');
          navigator().pop();
        })),
        MenuRow('Add to Playlist', trailing: RowTrailing.chevron, payload: MenuAction(() async {
          push(playlists.chooser(await s.library.ids(query)));
        })),
        ...extra,
      ]),
      onSelect: _runAction,
    );
  }

  WheelScreen ratingPicker(Track t) {
    return ListScreen(
      title: 'Rating',
      initialIndex: 5 - t.rating,
      source: StaticListSource([
        for (var stars = 5; stars >= 0; stars--)
          MenuRow(stars == 0 ? 'No Rating' : _stars(stars),
              trailing: t.rating == stars ? RowTrailing.check : RowTrailing.none, payload: stars),
      ]),
      onSelect: (screen, i, row) async {
        final stars = row!.payload! as int;
        if (s.playback.state.value.track?.id == t.id) {
          await s.playback.setRating(stars);
        } else {
          await s.userData.setRating(t.id, stars);
        }
        s.showToast(stars == 0 ? 'Rating cleared' : 'Rated ${_stars(stars)}');
        navigator().pop();
      },
    );
  }

  static String _stars(int n) => n == 0 ? '—' : '★' * n;

  WheelScreen trackInfo(Track t) => InfoScreen(t.title, () async => [
        ('Artist', t.artist),
        ('Album', t.album),
        if (t.albumArtist != t.artist) ('Album Artist', t.albumArtist),
        if (t.genre != null) ('Genre', t.genre!),
        if (t.composer != null) ('Composer', t.composer!),
        if (t.year != null) ('Year', '${t.year}'),
        if (t.trackNo != null) ('Track', '${t.trackNo}'),
        if (t.discNo != null) ('Disc', '${t.discNo}'),
        ('Time', formatClock(t.duration)),
        ('Format', [t.format?.toUpperCase(), t.codec?.toUpperCase()].whereType<String>().toSet().join(' · ')),
        if (t.bitrate != null) ('Bit Rate', '${t.bitrate} kbps'),
        if (t.sampleRate != null) ('Sample Rate', '${(t.sampleRate! / 1000).toStringAsFixed(1)} kHz'),
        ('Plays', '${t.playCount}'),
        ('Rating', _stars(t.rating)),
        if (!t.isAvailable) ('Status', _reason(t.unavailableReason)),
        ('Location', t.path ?? t.uri),
      ]);

  static String _reason(String? r) => switch (r) {
        'missing' => 'File missing',
        'volume_offline' => 'Drive disconnected',
        'protected' => 'Protected (see Playback)',
        'cloud' => 'Not downloaded',
        'unsupported' => 'Unsupported on this device',
        'excluded' => 'In an excluded folder',
        _ => 'Unavailable',
      };

  static String reasonLabel(String? r) => _reason(r);

  /// Runs a [MenuAction] row payload.
  Future<void> _runAction(ListScreen screen, int i, MenuRow? row) async {
    final action = row?.payload;
    if (action is MenuAction) await action.run();
  }

  RowAction get runAction => _runAction;

  // ------------------------------------------------------------ Cover Flow

  WheelScreen coverFlow() => CoverFlowScreen(
        albums: PagedListSource<AlbumEntry>(
          counter: s.library.albumCount,
          loader: (o, l) => s.library.albums(o, l),
          toRow: (a, i) => MenuRow(a.title, detail: a.artist, artworkKey: a.artworkHash, payload: a),
          letterIndex: (letter) => _letterIndex('albums', 'sort_title', 'track_count > 0', letter),
          pageSize: 60,
        ),
        tracksFor: (album) => PagedListSource<Track>(
          counter: () => s.library.count(AlbumTracksQuery(album.id)),
          loader: (o, l) => s.library.page(AlbumTracksQuery(album.id), o, l),
          toRow: (t, i) => MenuRow(t.title, value: formatClock(t.duration), payload: t),
        ),
        onPlay: (album, index) async {
          await s.playback.playQuery(AlbumTracksQuery(album.id), startIndex: index);
          showNowPlaying();
        },
      );

  // ---------------------------------------------------------------- search

  WheelScreen search() {
    late TextEntryScreen screen;
    Timer? debounce;
    screen = TextEntryScreen(
      title: 'Search',
      onChanged: (text) {
        debounce?.cancel();
        if (text.trim().isEmpty) {
          screen.status = null;
          screen.changed();
          return;
        }
        debounce = Timer(const Duration(milliseconds: 180), () async {
          final n = await s.library.count(SearchQuery(text));
          if (screen.isDisposed) return;
          screen.status = n == 0 ? 'No results' : (n >= 500 ? '500+ songs' : pluralize(n, 'song'));
          screen.changed();
        });
      },
      onDone: (text) {
        if (text.isEmpty) return;
        push(tracks('Results', SearchQuery(text)));
      },
    );
    return screen;
  }

  // ---------------------------------------------------------------- extras

  WheelScreen extras() {
    return ListScreen(
      title: 'Extras',
      source: StaticListSource([
        const MenuRow('Clock', trailing: RowTrailing.chevron, payload: 'clock'),
        if (profile.hasStopwatch) const MenuRow('Stopwatch', trailing: RowTrailing.chevron, payload: 'stopwatch'),
        const MenuRow('Up Next', trailing: RowTrailing.chevron, payload: 'queue'),
        const MenuRow('Library Info', trailing: RowTrailing.chevron, payload: 'info'),
      ]),
      onSelect: (screen, i, row) {
        switch (row?.payload) {
          case 'clock':
            push(ClockScreen());
          case 'stopwatch':
            push(StopwatchScreen());
          case 'queue':
            push(upNext());
          case 'info':
            push(settings.libraryInfo());
        }
      },
    );
  }

  WheelScreen upNext() {
    final source = AsyncListSource(() async {
      final tracks = await s.playback.queueTracks();
      final current = s.playback.queue.position;
      if (tracks.isEmpty) return const [MenuRow('Nothing queued', enabled: false)];
      return [
        for (var i = 0; i < tracks.length && i < 2000; i++)
          MenuRow(tracks[i].title,
              detail: tracks[i].artist,
              trailing: i == current ? RowTrailing.nowPlaying : RowTrailing.none,
              payload: i),
      ];
    });
    return ListScreen(
      title: 'Up Next',
      source: source,
      initialIndex: s.playback.queue.position,
      onSelect: (screen, i, row) async {
        final index = row?.payload;
        if (index is int) {
          await s.playback.jumpTo(index);
          showNowPlaying();
        }
      },
      onHold: (screen, i, row) async {
        final index = row?.payload;
        if (index is int) {
          await s.playback.removeFromQueue(index);
          s.showToast('Removed from Up Next');
          await source.refresh();
        }
      },
    );
  }

  /// Refreshes every list on the stack after the library changes.
  void refreshAll() {
    for (final screen in navigator().stack) {
      switch (screen) {
        case ListScreen(:final source):
          unawaited(source.refresh());
        case CoverFlowScreen(:final albums):
          unawaited(albums.refresh());
        default:
          break;
      }
    }
  }
}

/// A row payload that performs an action when selected.
class MenuAction {
  const MenuAction(this.run);
  final Future<void> Function() run;
}

class _ShuffleMarker {
  const _ShuffleMarker();
}

class _RootSource extends StaticListSource {
  _RootSource(this.b, this.p) : super(b.rootRows(p)) {
    _hadTrack = b.s.playback.state.value.hasTrack;
    b.s.playback.state.addListener(_onPlayback);
    b.s.backlight.addListener(_rebuild);
  }
  final MenuBuilder b;
  final ThemeProfile p;
  late bool _hadTrack;

  void _onPlayback() {
    final has = b.s.playback.state.value.hasTrack;
    if (has != _hadTrack) {
      _hadTrack = has;
      _rebuild();
    }
  }

  void _rebuild() => replace(b.rootRows(p));

  @override
  void dispose() {
    b.s.playback.state.removeListener(_onPlayback);
    b.s.backlight.removeListener(_rebuild);
    super.dispose();
  }
}
