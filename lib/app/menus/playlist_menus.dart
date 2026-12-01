import 'dart:async';

import '../../data/models/library_models.dart';
import '../../data/queries.dart';
import '../../navigation/extra_screens.dart';
import '../../navigation/list_source.dart';
import '../../navigation/screens.dart';
import 'menu_builder.dart';

/// Playlists: built-in smart lists, user playlists, smart playlist builder.
class PlaylistMenus {
  PlaylistMenus(this.b);
  final MenuBuilder b;

  static const _builtIns = <(String, TrackListQuery)>[
    ('Favorites', FavoritesQuery()),
    ('Recently Added', RecentlyAddedQuery()),
    ('Recently Played', RecentlyPlayedQuery()),
    ('Most Played', MostPlayedQuery()),
    ('Top Rated', TopRatedQuery()),
  ];

  WheelScreen menu() {
    late final AsyncListSource source;
    source = AsyncListSource(() async {
      final lists = await b.s.playlists.all();
      return [
        for (final (name, q) in _builtIns) MenuRow(name, trailing: RowTrailing.chevron, payload: q),
        for (final p in lists)
          MenuRow(p.name,
              trailing: RowTrailing.chevron,
              value: p.kind == PlaylistKind.smart ? '⚙' : null,
              payload: p),
        MenuRow('New Playlist…', payload: MenuAction(() async => b.push(newPlaylist(onCreated: (_) => source.refresh())))),
        MenuRow('New Smart Playlist…', payload: MenuAction(() async => b.push(smartWizard(onCreated: source.refresh)))),
      ];
    });
    return ListScreen(
      title: 'Playlists',
      source: source,
      onSelect: (screen, i, row) async {
        final payload = row?.payload;
        switch (payload) {
          case final TrackListQuery q:
            b.push(b.tracks(row!.label, q, shufflePrefix: true));
          case final Playlist p:
            b.push(open(p));
          case final MenuAction a:
            await a.run();
        }
      },
      onHold: (screen, i, row) {
        final payload = row?.payload;
        switch (payload) {
          case final TrackListQuery q:
            b.push(b.collectionOptions(row!.label, q));
          case final Playlist p:
            b.push(options(p, onChanged: source.refresh));
        }
      },
    );
  }

  /// A playlist's songs. Holding Select on a manual playlist's song offers
  /// removal and reordering.
  ListScreen open(Playlist p) {
    final query = b.s.playlists.queryFor(p);
    late ListScreen screen;
    screen = b.tracks(
      p.name,
      query,
      shufflePrefix: true,
      onHoldOverride: (s, index, row) {
        final t = row?.payload;
        if (t is! Track) return;
        final entryIndex = index - 1; // after the Shuffle row
        b.push(b.trackOptions(t, extra: [
          if (p.kind == PlaylistKind.manual) ...[
            MenuRow('Remove from Playlist', payload: MenuAction(() async {
              await b.s.playlists.removeAt(p.id, entryIndex);
              b.s.showToast('Removed');
              b.navigator().pop();
              await screen.source.refresh();
            })),
            MenuRow('Reorder Playlist', trailing: RowTrailing.chevron, payload: MenuAction(() async {
              b.push(await reorder(p, onDone: screen.source.refresh));
            })),
          ],
        ]));
      },
    );
    return screen;
  }

  WheelScreen options(Playlist p, {required Future<void> Function() onChanged}) {
    return b.collectionOptions(p.name, b.s.playlists.queryFor(p), extra: [
      MenuRow('Rename', trailing: RowTrailing.chevron, payload: MenuAction(() async {
        b.push(TextEntryScreen(
          title: 'Rename',
          initial: p.name,
          onDone: (name) async {
            if (name.isEmpty) return;
            await b.s.playlists.rename(p.id, name);
            await onChanged();
            b.navigator()
              ..pop()
              ..pop();
          },
        ));
      })),
      if (p.kind == PlaylistKind.manual)
        MenuRow('Reorder', trailing: RowTrailing.chevron, payload: MenuAction(() async {
          b.push(await reorder(p, onDone: onChanged));
        })),
      MenuRow('Delete Playlist', trailing: RowTrailing.chevron, payload: MenuAction(() async {
        b.push(confirm('Delete “${p.name}”?', 'Delete', () async {
          await b.s.playlists.delete(p.id);
          await onChanged();
          b.s.showToast('Playlist deleted');
          b.navigator()
            ..pop()
            ..pop();
        }));
      })),
    ]);
  }

  Future<WheelScreen> reorder(Playlist p, {required Future<void> Function() onDone}) async {
    final tracks = await b.s.library.page(PlaylistTracksQuery(p.id), 0, 5000);
    return ReorderScreen(
      title: 'Reorder',
      source: StaticListSource([for (final t in tracks) MenuRow(t.title, detail: t.artist, payload: t)]),
      onMove: (from, to) async {
        await b.s.playlists.move(p.id, from, to);
        await onDone();
      },
    );
  }

  /// Pick a manual playlist to add [trackIds] to.
  WheelScreen chooser(List<int> trackIds) {
    return ListScreen(
      title: 'Add to Playlist',
      source: AsyncListSource(() async {
        final lists = (await b.s.playlists.all()).where((p) => p.kind == PlaylistKind.manual);
        return [
          MenuRow('New Playlist…', payload: MenuAction(() async {
            b.navigator().replaceTop(newPlaylist(
              addTracks: trackIds,
              onCreated: (_) async {},
            ));
          })),
          for (final p in lists) MenuRow(p.name, value: '${p.trackCount}', payload: p),
        ];
      }),
      onSelect: (screen, i, row) async {
        final payload = row?.payload;
        if (payload is MenuAction) {
          await payload.run();
        } else if (payload is Playlist) {
          await b.s.playlists.addTracks(payload.id, trackIds);
          b.s.showToast(trackIds.length == 1 ? 'Added to ${payload.name}' : 'Added ${trackIds.length} songs');
          b.navigator().pop();
        }
      },
    );
  }

  WheelScreen newPlaylist({List<int> addTracks = const [], required Future<void> Function(int id) onCreated}) {
    return TextEntryScreen(
      title: 'New Playlist',
      onDone: (name) async {
        if (name.isEmpty) {
          b.s.showToast('Enter a name');
          return;
        }
        final id = await b.s.playlists.create(name);
        if (addTracks.isNotEmpty) await b.s.playlists.addTracks(id, addTracks);
        await onCreated(id);
        b.s.showToast(addTracks.isEmpty ? 'Hold Select on songs to add them' : 'Playlist created');
        b.navigator().pop();
      },
    );
  }

  WheelScreen confirm(String title, String action, Future<void> Function() onConfirm) {
    return ListScreen(
      title: title,
      source: StaticListSource([
        const MenuRow('Cancel', payload: false),
        MenuRow(action, payload: true),
      ]),
      onSelect: (screen, i, row) async {
        if (row?.payload == true) {
          await onConfirm();
        } else {
          b.navigator().pop();
        }
      },
    );
  }

  // ------------------------------------------------------ smart playlists

  /// A wheel-friendly rule builder: pick a rule, pick its value, add more or
  /// create.
  WheelScreen smartWizard({required Future<void> Function() onCreated}) {
    final rules = <SmartRule>[];
    final labels = <String>[];
    late ListScreen summary;

    void addRule(List<SmartRule> newRules, String label) {
      rules.addAll(newRules);
      labels.add(label);
      (summary.source as AsyncListSource).refresh();
    }

    summary = ListScreen(
      title: 'Smart Playlist',
      source: AsyncListSource(() async => [
            for (final l in labels) MenuRow(l, value: '✓', enabled: false),
            MenuRow(rules.isEmpty ? 'Add Rule' : 'Add Another Rule', trailing: RowTrailing.chevron,
                payload: MenuAction(() async => b.push(_ruleFields(addRule)))),
            if (rules.isNotEmpty)
              MenuRow('Create', trailing: RowTrailing.chevron, payload: MenuAction(() async {
                b.push(TextEntryScreen(
                  title: 'Name',
                  initial: labels.join(', ').length > 40 ? labels.first : labels.join(', '),
                  onDone: (name) async {
                    if (name.isEmpty) return;
                    final smart = SmartRules(rules: List.of(rules), limit: 500);
                    try {
                      await b.s.playlists.createSmart(name, smart);
                      await onCreated();
                      b.s.showToast('Smart playlist created');
                      b.navigator()
                        ..pop()
                        ..pop();
                    } on ArgumentError catch (e) {
                      b.s.showToast('${e.message}');
                    }
                  },
                ));
              })),
          ]),
      onSelect: b.runAction,
    );
    return summary;
  }

  WheelScreen _ruleFields(void Function(List<SmartRule>, String) add) {
    void done(List<SmartRule> r, String label) {
      add(r, label);
      // Back to the summary.
      while (b.navigator().top.title != 'Smart Playlist' && b.navigator().depth > 1) {
        b.navigator().pop();
      }
    }

    Future<WheelScreen> valuePicker(String title, Future<List<String>> values, SmartField field) async {
      final list = await values;
      return ListScreen(
        title: title,
        source: StaticListSource([for (final v in list) MenuRow(v, payload: v)]),
        onSelect: (s, i, row) => done([SmartRule(field, SmartOperator.isEqual, row!.label)], '$title: ${row.label}'),
      );
    }

    Future<List<String>> names(String table) async {
      final r = await b.s.db.select('SELECT name FROM $table WHERE track_count > 0 ORDER BY sort_name LIMIT 2000');
      return [for (final row in r.rows) row[0] as String];
    }

    WheelScreen choices(String title, List<(String, SmartRule)> options) => ListScreen(
          title: title,
          source: StaticListSource([for (final (l, r) in options) MenuRow(l, payload: r)]),
          onSelect: (s, i, row) => done([row!.payload! as SmartRule], '$title ${row.label}'),
        );

    const days = [7, 14, 30, 90, 365];
    return ListScreen(
      title: 'Rule',
      source: StaticListSource([
        for (final l in [
          'Genre', 'Artist', 'Album', 'Composer', 'Rating', 'Play Count', 'Decade', 'Added',
          'Played', 'Not Played', 'Favorites', 'Format',
        ])
          MenuRow(l, trailing: RowTrailing.chevron, payload: l),
      ]),
      onSelect: (screen, i, row) async {
        switch (row?.payload) {
          case 'Genre':
            b.push(await valuePicker('Genre', names('genres'), SmartField.genre));
          case 'Artist':
            b.push(await valuePicker('Artist', names('artists'), SmartField.artist));
          case 'Album':
            final r = await b.s.db.select('SELECT DISTINCT title FROM albums WHERE track_count > 0 ORDER BY sort_title LIMIT 2000');
            b.push(await valuePicker('Album', Future.value([for (final x in r.rows) x[0] as String]), SmartField.album));
          case 'Composer':
            b.push(await valuePicker('Composer', names('composers'), SmartField.composer));
          case 'Format':
            final r = await b.s.db.select('SELECT DISTINCT format FROM tracks WHERE hidden = 0 AND format IS NOT NULL ORDER BY format');
            b.push(await valuePicker('Format', Future.value([for (final x in r.rows) x[0] as String]), SmartField.format));
          case 'Rating':
            b.push(choices('Rating', [
              for (var n = 5; n >= 1; n--)
                ('at least ${'★' * n}', SmartRule(SmartField.rating, SmartOperator.greaterThan, n - 1)),
            ]));
          case 'Play Count':
            b.push(choices('Played', [
              for (final n in [0, 5, 10, 25, 50])
                ('more than $n times', SmartRule(SmartField.playCount, SmartOperator.greaterThan, n)),
              ('never', const SmartRule(SmartField.playCount, SmartOperator.isEqual, 0)),
            ]));
          case 'Decade':
            final decades = await b.s.db.select(
                'SELECT DISTINCT (year / 10) * 10 AS d FROM tracks WHERE hidden = 0 AND year IS NOT NULL ORDER BY d DESC');
            b.push(ListScreen(
              title: 'Decade',
              source: StaticListSource([
                for (final row in decades.rows) MenuRow('${row[0]}s', payload: (row[0] as num).toInt()),
              ]),
              onSelect: (s, i, row) {
                final d = row!.payload! as int;
                done([
                  SmartRule(SmartField.year, SmartOperator.greaterThan, d - 1),
                  SmartRule(SmartField.year, SmartOperator.lessThan, d + 10),
                ], 'Decade ${d}s');
              },
            ));
          case 'Added':
            b.push(choices('Added', [
              for (final d in days) ('in the last $d days', SmartRule(SmartField.dateAdded, SmartOperator.inLastDays, d)),
            ]));
          case 'Played':
            b.push(choices('Played', [
              for (final d in days) ('in the last $d days', SmartRule(SmartField.lastPlayed, SmartOperator.inLastDays, d)),
            ]));
          case 'Not Played':
            b.push(choices('Not played', [
              for (final d in days)
                ('in the last $d days', SmartRule(SmartField.lastPlayed, SmartOperator.notInLastDays, d)),
            ]));
          case 'Favorites':
            done(const [SmartRule(SmartField.favorite, SmartOperator.isEqual, true)], 'Favorites only');
        }
      },
    );
  }
}
