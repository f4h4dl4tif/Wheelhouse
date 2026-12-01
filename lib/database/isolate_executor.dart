import 'dart:async';
import 'dart:isolate';

import 'database_opener.dart';
import 'direct_executor.dart';
import 'sql_executor.dart';

/// Error raised in the database isolate and rethrown on the caller's side.
class DatabaseException implements Exception {
  DatabaseException(this.message, this.sql);
  final String message;
  final String? sql;
  @override
  String toString() => 'DatabaseException: $message${sql == null ? '' : ' [$sql]'}';
}

/// [SqlExecutor] that runs every statement on a dedicated, long-lived isolate
/// holding its own SQLite connection. Calls are serialised in order.
class IsolateSqlExecutor implements SqlExecutor {
  IsolateSqlExecutor._(this._isolate, this._commands, this._responses);

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _responses;
  final Map<int, Completer<Object?>> _pending = {};
  int _nextId = 0;
  bool _closed = false;

  static Future<IsolateSqlExecutor> spawn(String path) async {
    final responses = ReceivePort('wheelhouse-db-responses');
    final ready = Completer<SendPort>();
    late IsolateSqlExecutor executor;

    responses.listen((message) {
      if (!ready.isCompleted) {
        if (message is SendPort) {
          ready.complete(message);
        } else {
          ready.completeError(DatabaseException('$message', null));
        }
        return;
      }
      executor._onResponse(message as List<Object?>);
    });

    final isolate = await Isolate.spawn(
      _databaseMain,
      (responses.sendPort, path),
      debugName: 'wheelhouse-db',
      errorsAreFatal: false,
    );
    final commands = await ready.future;
    executor = IsolateSqlExecutor._(isolate, commands, responses);
    return executor;
  }

  void _onResponse(List<Object?> message) {
    final id = message[0] as int;
    final ok = message[1] as bool;
    final completer = _pending.remove(id);
    if (completer == null) return;
    if (ok) {
      completer.complete(message[2]);
    } else {
      completer.completeError(
        DatabaseException(message[2] as String, message[3] as String?),
      );
    }
  }

  Future<Object?> _send(int op, String? sql, Object? payload) {
    if (_closed) {
      return Future.error(DatabaseException('Database is closed', sql));
    }
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _commands.send([id, op, sql, payload]);
    return completer.future;
  }

  @override
  Future<QueryResult> select(String sql, [List<Object?> args = const []]) async {
    final r = await _send(_opSelect, sql, args) as List<Object?>;
    return QueryResult(
      (r[0] as List).cast<String>(),
      (r[1] as List).cast<List<Object?>>(),
    );
  }

  @override
  Future<({int changes, int lastId})> execute(
    String sql, [
    List<Object?> args = const [],
  ]) async {
    final r = await _send(_opExecute, sql, args) as List<Object?>;
    return (changes: r[0] as int, lastId: r[1] as int);
  }

  @override
  Future<void> batch(List<SqlCommand> commands) async {
    if (commands.isEmpty) return;
    await _send(_opBatch, null, [
      for (final c in commands) [c.sql, c.args],
    ]);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    await _send(_opClose, null, null);
    _closed = true;
    _responses.close();
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }
}

const _opSelect = 0;
const _opExecute = 1;
const _opBatch = 2;
const _opClose = 3;

void _databaseMain((SendPort, String) init) {
  final (replyTo, path) = init;
  final DirectSqlExecutor executor;
  try {
    executor = DirectSqlExecutor(openLibraryDatabase(path));
  } catch (e) {
    replyTo.send('Failed to open database: $e');
    return;
  }
  final inbox = ReceivePort('wheelhouse-db-commands');
  replyTo.send(inbox.sendPort);

  inbox.listen((raw) {
    final message = raw as List<Object?>;
    final id = message[0] as int;
    final op = message[1] as int;
    final sql = message[2] as String?;
    final payload = message[3];
    try {
      switch (op) {
        case _opSelect:
          final r = executor.selectSync(sql!, (payload as List).cast<Object?>());
          replyTo.send([id, true, [r.columns, r.rows]]);
        case _opExecute:
          final r = executor.executeSync(sql!, (payload as List).cast<Object?>());
          replyTo.send([id, true, [r.changes, r.lastId]]);
        case _opBatch:
          executor.batchSync([
            for (final c in (payload as List).cast<List<Object?>>())
              SqlCommand(c[0] as String, (c[1] as List).cast<Object?>()),
          ]);
          replyTo.send([id, true, null]);
        case _opClose:
          executor.close();
          replyTo.send([id, true, null]);
          inbox.close();
      }
    } catch (e) {
      replyTo.send([id, false, e.toString(), sql]);
    }
  });
}
