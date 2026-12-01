import 'dart:convert';

/// How the Artists menu groups tracks.
enum ArtistGrouping { albumArtist, trackArtist }

/// A compiled SQL fragment: `FROM ... WHERE ...` plus ordering and arguments.
class CompiledQuery {
  const CompiledQuery(
    this.where,
    this.orderBy,
    this.args, {
    this.limit,
    this.extraJoin = '',
  });
  final String where; // without the WHERE keyword; references alias `t`
  final String orderBy;
  final List<Object?> args;
  final int? limit; // hard cap for "Top N" style lists
  final String extraJoin; // e.g. playlist_tracks for positional order
}

const _albumOrder = 'al.sort_title, t.disc_no, t.track_no, t.title_sort';

/// Describes any list of tracks the UI can show or play.
sealed class TrackListQuery {
  const TrackListQuery();

  CompiledQuery compile(ArtistGrouping grouping);

  /// Stable identity, used for caching pages.
  String get cacheKey;
}

class AllSongsQuery extends TrackListQuery {
  const AllSongsQuery();
  @override
  CompiledQuery compile(ArtistGrouping g) =>
      const CompiledQuery('t.hidden = 0', 't.title_sort, t.id', []);
  @override
  String get cacheKey => 'songs';
}

class AlbumTracksQuery extends TrackListQuery {
  const AlbumTracksQuery(this.albumId);
  final int albumId;
  @override
  CompiledQuery compile(ArtistGrouping g) => CompiledQuery(
        't.hidden = 0 AND t.album_id = ?',
        't.disc_no, t.track_no, t.title_sort',
        [albumId],
      );
  @override
  String get cacheKey => 'album:$albumId';
}

class ArtistTracksQuery extends TrackListQuery {
  const ArtistTracksQuery(this.artistId, {this.albumId});
  final int artistId;
  final int? albumId;
  @override
  CompiledQuery compile(ArtistGrouping g) {
    final column =
        g == ArtistGrouping.albumArtist ? 't.album_artist_id' : 't.artist_id';
    return CompiledQuery(
      't.hidden = 0 AND $column = ?${albumId == null ? '' : ' AND t.album_id = ?'}',
      'al.year, $_albumOrder',
      [artistId, ?albumId],
    );
  }

  @override
  String get cacheKey => 'artist:$artistId:${albumId ?? '*'}';
}

class GenreTracksQuery extends TrackListQuery {
  const GenreTracksQuery(this.genreId);
  final int genreId;
  @override
  CompiledQuery compile(ArtistGrouping g) => CompiledQuery(
        't.hidden = 0 AND t.genre_id = ?',
        'aa.sort_name, $_albumOrder',
        [genreId],
      );
  @override
  String get cacheKey => 'genre:$genreId';
}

class ComposerTracksQuery extends TrackListQuery {
  const ComposerTracksQuery(this.composerId);
  final int composerId;
  @override
  CompiledQuery compile(ArtistGrouping g) => CompiledQuery(
        't.hidden = 0 AND t.composer_id = ?',
        _albumOrder,
        [composerId],
      );
  @override
  String get cacheKey => 'composer:$composerId';
}

class RecentlyAddedQuery extends TrackListQuery {
  const RecentlyAddedQuery({this.limit = 200});
  final int limit;
  @override
  CompiledQuery compile(ArtistGrouping g) => CompiledQuery(
        't.hidden = 0',
        't.date_added DESC, $_albumOrder',
        [],
        limit: limit,
      );
  @override
  String get cacheKey => 'recently-added';
}

class RecentlyPlayedQuery extends TrackListQuery {
  const RecentlyPlayedQuery({this.limit = 200});
  final int limit;
  @override
  CompiledQuery compile(ArtistGrouping g) => CompiledQuery(
        't.hidden = 0 AND t.last_played IS NOT NULL',
        't.last_played DESC',
        [],
        limit: limit,
      );
  @override
  String get cacheKey => 'recently-played';
}

class MostPlayedQuery extends TrackListQuery {
  const MostPlayedQuery({this.limit = 100});
  final int limit;
  @override
  CompiledQuery compile(ArtistGrouping g) => CompiledQuery(
        't.hidden = 0 AND t.play_count > 0',
        't.play_count DESC, t.last_played DESC',
        [],
        limit: limit,
      );
  @override
  String get cacheKey => 'most-played';
}

class FavoritesQuery extends TrackListQuery {
  const FavoritesQuery();
  @override
  CompiledQuery compile(ArtistGrouping g) => const CompiledQuery(
        't.hidden = 0 AND f.track_id IS NOT NULL',
        'f.added_at DESC',
        [],
      );
  @override
  String get cacheKey => 'favorites';
}

class TopRatedQuery extends TrackListQuery {
  const TopRatedQuery({this.minRating = 4});
  final int minRating;
  @override
  CompiledQuery compile(ArtistGrouping g) => CompiledQuery(
        't.hidden = 0 AND r.rating >= ?',
        'r.rating DESC, t.play_count DESC, t.title_sort',
        [minRating],
      );
  @override
  String get cacheKey => 'top-rated:$minRating';
}

class PlaylistTracksQuery extends TrackListQuery {
  const PlaylistTracksQuery(this.playlistId);
  final int playlistId;
  @override
  CompiledQuery compile(ArtistGrouping g) => CompiledQuery(
        't.hidden = 0 AND pt.playlist_id = ?',
        'pt.position',
        [playlistId],
        extraJoin: 'JOIN playlist_tracks pt ON pt.track_id = t.id',
      );
  @override
  String get cacheKey => 'playlist:$playlistId';
}

/// Full-text search over title / artist / album / composer / genre.
class SearchQuery extends TrackListQuery {
  const SearchQuery(this.text);
  final String text;

  /// Converts free text to a safe FTS5 prefix query: `"bea"* "abb"*`.
  static String? ftsExpression(String text) {
    final terms = text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll('"', ''))
        .where((t) => t.isNotEmpty)
        .toList();
    if (terms.isEmpty) return null;
    return terms.map((t) => '"$t"*').join(' ');
  }

  @override
  CompiledQuery compile(ArtistGrouping g) {
    final expr = ftsExpression(text);
    if (expr == null) return const CompiledQuery('0', 't.id', []);
    return CompiledQuery(
      't.hidden = 0 AND t.id IN (SELECT rowid FROM tracks_fts WHERE tracks_fts MATCH ?)',
      't.title_sort',
      [expr],
      limit: 500,
    );
  }

  @override
  String get cacheKey => 'search:$text';
}

class SmartPlaylistQuery extends TrackListQuery {
  const SmartPlaylistQuery(this.playlistId, this.rules);
  final int playlistId;
  final SmartRules rules;
  @override
  CompiledQuery compile(ArtistGrouping g) => rules.compile();
  @override
  String get cacheKey => 'smart:$playlistId:${rules.hashCode}';
}

// --------------------------------------------------------------------------
// Smart playlists
// --------------------------------------------------------------------------

enum SmartField {
  title('t.title', SmartFieldKind.text),
  artist('ar.name', SmartFieldKind.text),
  albumArtist('aa.name', SmartFieldKind.text),
  album('al.title', SmartFieldKind.text),
  genre('g.name', SmartFieldKind.text),
  composer('c.name', SmartFieldKind.text),
  format('t.format', SmartFieldKind.text),
  year('t.year', SmartFieldKind.number),
  rating('COALESCE(r.rating, 0)', SmartFieldKind.number),
  playCount('t.play_count', SmartFieldKind.number),
  durationSeconds('(t.duration_ms / 1000)', SmartFieldKind.number),
  bitrate('t.bitrate', SmartFieldKind.number),
  lastPlayed('t.last_played', SmartFieldKind.date),
  dateAdded('t.date_added', SmartFieldKind.date),
  favorite('(f.track_id IS NOT NULL)', SmartFieldKind.boolean);

  const SmartField(this.sql, this.kind);
  final String sql;
  final SmartFieldKind kind;
}

/// Value type of a [SmartField]; decides which operators apply.
enum SmartFieldKind { text, number, date, boolean }

enum SmartOperator {
  isEqual,
  isNot,
  contains,
  notContains,
  startsWith,
  greaterThan,
  lessThan,
  inLastDays,
  notInLastDays,
}

class SmartRule {
  const SmartRule(this.field, this.op, this.value);
  final SmartField field;
  final SmartOperator op;
  final Object value; // String, num or bool depending on field

  Map<String, Object> toJson() =>
      {'field': field.name, 'op': op.name, 'value': value};

  factory SmartRule.fromJson(Map<String, Object?> json) => SmartRule(
        SmartField.values.byName(json['field'] as String),
        SmartOperator.values.byName(json['op'] as String),
        json['value']!,
      );

  /// Returns a parameterised predicate, or throws [ArgumentError] when the
  /// operator does not apply to the field (rules are validated on save).
  (String, List<Object?>) compile(int nowMs) {
    final f = field.sql;
    switch ((field.kind, op)) {
      case (SmartFieldKind.text, SmartOperator.isEqual):
        return ('$f = ? COLLATE NOCASE', [value.toString()]);
      case (SmartFieldKind.text, SmartOperator.isNot):
        return ('COALESCE($f, \'\') <> ? COLLATE NOCASE', [value.toString()]);
      case (SmartFieldKind.text, SmartOperator.contains):
        return ("$f LIKE ? ESCAPE '\\'", ['%${_escapeLike(value.toString())}%']);
      case (SmartFieldKind.text, SmartOperator.notContains):
        return (
          "COALESCE($f, '') NOT LIKE ? ESCAPE '\\'",
          ['%${_escapeLike(value.toString())}%'],
        );
      case (SmartFieldKind.text, SmartOperator.startsWith):
        return ("$f LIKE ? ESCAPE '\\'", ['${_escapeLike(value.toString())}%']);
      case (SmartFieldKind.number, SmartOperator.isEqual):
        return ('$f = ?', [_num(value)]);
      case (SmartFieldKind.number, SmartOperator.isNot):
        return ('COALESCE($f, -1) <> ?', [_num(value)]);
      case (SmartFieldKind.number, SmartOperator.greaterThan):
        return ('$f > ?', [_num(value)]);
      case (SmartFieldKind.number, SmartOperator.lessThan):
        return ('$f < ?', [_num(value)]);
      case (SmartFieldKind.date, SmartOperator.inLastDays):
        return ('$f >= ?', [nowMs - _num(value).toInt() * Duration.millisecondsPerDay]);
      case (SmartFieldKind.date, SmartOperator.notInLastDays):
        return (
          '($f IS NULL OR $f < ?)',
          [nowMs - _num(value).toInt() * Duration.millisecondsPerDay],
        );
      case (SmartFieldKind.boolean, SmartOperator.isEqual):
        return ('$f = ?', [value == true ? 1 : 0]);
      case (SmartFieldKind.boolean, SmartOperator.isNot):
        return ('$f <> ?', [value == true ? 1 : 0]);
      default:
        throw ArgumentError('Operator ${op.name} does not apply to ${field.name}');
    }
  }

  static num _num(Object v) => v is num ? v : num.parse(v.toString());
  static String _escapeLike(String v) =>
      v.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');
}

enum SmartOrder { random, title, recentlyAdded, mostPlayed, recentlyPlayed, highestRated }

class SmartRules {
  const SmartRules({
    required this.rules,
    this.matchAll = true,
    this.limit,
    this.order = SmartOrder.title,
    this.nowMs,
  });

  final List<SmartRule> rules;
  final bool matchAll;
  final int? limit;
  final SmartOrder order;

  /// Fixed clock for tests; defaults to the current time at compile.
  final int? nowMs;

  CompiledQuery compile() {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final parts = <String>[];
    final args = <Object?>[];
    for (final rule in rules) {
      final (sql, a) = rule.compile(now);
      parts.add('($sql)');
      args.addAll(a);
    }
    final joined = parts.isEmpty ? '1' : parts.join(matchAll ? ' AND ' : ' OR ');
    final orderBy = switch (order) {
      SmartOrder.random => 'random()',
      SmartOrder.title => 't.title_sort',
      SmartOrder.recentlyAdded => 't.date_added DESC',
      SmartOrder.mostPlayed => 't.play_count DESC',
      SmartOrder.recentlyPlayed => 't.last_played DESC',
      SmartOrder.highestRated => 'COALESCE(r.rating, 0) DESC, t.play_count DESC',
    };
    return CompiledQuery('t.hidden = 0 AND ($joined)', orderBy, args, limit: limit);
  }

  /// Validates every rule; returns an error message or null.
  String? validate() {
    try {
      compile();
      return null;
    } on ArgumentError catch (e) {
      return e.message.toString();
    } on FormatException catch (e) {
      return e.message;
    }
  }

  String toJson() => jsonEncode({
        'matchAll': matchAll,
        'limit': limit,
        'order': order.name,
        'rules': [for (final r in rules) r.toJson()],
      });

  factory SmartRules.fromJson(String source) {
    final json = jsonDecode(source) as Map<String, Object?>;
    return SmartRules(
      matchAll: json['matchAll'] as bool? ?? true,
      limit: json['limit'] as int?,
      order: SmartOrder.values.byName(json['order'] as String? ?? 'title'),
      rules: [
        for (final r in (json['rules'] as List? ?? const []))
          SmartRule.fromJson((r as Map).cast<String, Object?>()),
      ],
    );
  }

  @override
  int get hashCode => toJson().hashCode;

  @override
  bool operator ==(Object other) => other is SmartRules && other.toJson() == toJson();
}
