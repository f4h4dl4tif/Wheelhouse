import 'dart:async';

/// A compact, isolate-transferable query result.
class QueryResult {
  QueryResult(this.columns, this.rows);

  final List<String> columns;
  final List<List<Object?>> rows;

  late final Map<String, int> _index = {
    for (var i = 0; i < columns.length; i++) columns[i]: i,
  };

  bool get isEmpty => rows.isEmpty;
  int get length => rows.length;

  Iterable<Row> get iter sync* {
    for (final r in rows) {
      yield Row(this, r);
    }
  }

  Row operator [](int i) => Row(this, rows[i]);
  Row? get firstOrNull => rows.isEmpty ? null : Row(this, rows.first);

  int indexOf(String column) {
    final i = _index[column];
    if (i == null) throw ArgumentError('Unknown column "$column" in $columns');
    return i;
  }
}

/// Typed accessor over a single [QueryResult] row.
class Row {
  const Row(this._result, this._values);
  final QueryResult _result;
  final List<Object?> _values;

  Object? operator [](String column) => _values[_result.indexOf(column)];

  int int_(String c) => (this[c] as num).toInt();
  int? intOrNull(String c) => (this[c] as num?)?.toInt();
  String str(String c) => this[c] as String;
  String? strOrNull(String c) => this[c] as String?;
  bool boolean(String c) => int_(c) != 0;
}

/// One statement in a [SqlExecutor.batch].
class SqlCommand {
  const SqlCommand(this.sql, [this.args = const []]);
  final String sql;
  final List<Object?> args;
}

/// The single database access seam used by repositories.
///
/// Implementations execute SQL either in-process (tests, the scanner isolate)
/// or in a dedicated database isolate (the app), so the UI thread never runs
/// SQLite work.
abstract interface class SqlExecutor {
  Future<QueryResult> select(String sql, [List<Object?> args = const []]);

  /// Runs a statement; returns `(changes, lastInsertRowId)`.
  Future<({int changes, int lastId})> execute(
    String sql, [
    List<Object?> args = const [],
  ]);

  /// Runs all commands atomically inside one transaction.
  Future<void> batch(List<SqlCommand> commands);

  Future<void> close();
}
