import 'package:sqlite3/sqlite3.dart';

import 'sql_executor.dart';

/// Runs SQL synchronously on the calling isolate.
///
/// Used by the database isolate itself, the scanner isolate and unit tests.
class DirectSqlExecutor implements SqlExecutor {
  DirectSqlExecutor(this.db);

  final Database db;
  final Map<String, PreparedStatement> _cache = {};

  PreparedStatement _statement(String sql) {
    final cached = _cache[sql];
    if (cached != null) return cached;
    final stmt = db.prepare(sql, persistent: true);
    if (_cache.length > 128) {
      final evicted = _cache.remove(_cache.keys.first);
      evicted?.close();
    }
    return _cache[sql] = stmt;
  }

  QueryResult selectSync(String sql, [List<Object?> args = const []]) {
    final rs = _statement(sql).select(args);
    return QueryResult(
      List<String>.of(rs.columnNames),
      [for (final r in rs.rows) List<Object?>.of(r)],
    );
  }

  ({int changes, int lastId}) executeSync(
    String sql, [
    List<Object?> args = const [],
  ]) {
    _statement(sql).execute(args);
    return (changes: db.updatedRows, lastId: db.lastInsertRowId);
  }

  void batchSync(List<SqlCommand> commands) {
    final ownsTransaction = db.autocommit;
    if (ownsTransaction) db.execute('BEGIN IMMEDIATE');
    try {
      for (final c in commands) {
        _statement(c.sql).execute(c.args);
      }
      if (ownsTransaction) db.execute('COMMIT');
    } catch (_) {
      if (ownsTransaction) db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Runs [body] inside a transaction (nested calls join the outer one).
  T transactionSync<T>(T Function() body) {
    final ownsTransaction = db.autocommit;
    if (ownsTransaction) db.execute('BEGIN IMMEDIATE');
    try {
      final result = body();
      if (ownsTransaction) db.execute('COMMIT');
      return result;
    } catch (_) {
      if (ownsTransaction) db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<QueryResult> select(String sql, [List<Object?> args = const []]) async =>
      selectSync(sql, args);

  @override
  Future<({int changes, int lastId})> execute(
    String sql, [
    List<Object?> args = const [],
  ]) async =>
      executeSync(sql, args);

  @override
  Future<void> batch(List<SqlCommand> commands) async => batchSync(commands);

  @override
  Future<void> close() async {
    for (final s in _cache.values) {
      s.close();
    }
    _cache.clear();
    db.close();
  }
}
