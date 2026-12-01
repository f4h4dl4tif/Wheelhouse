import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../../database/database_opener.dart';
import '../../database/direct_executor.dart';
import '../artwork/artwork_store.dart';
import 'scan_engine.dart';
import 'scan_models.dart';

/// Events emitted by a running scan isolate.
sealed class ScanEvent {}

class ScanProgressEvent extends ScanEvent {
  ScanProgressEvent(this.progress);
  final ScanProgress progress;
}

/// A batch was committed: the UI may refresh visible lists.
class ScanBatchEvent extends ScanEvent {}

class ScanFinishedEvent extends ScanEvent {
  ScanFinishedEvent(this.summary);
  final ScanSummary summary;
}

class ScanFailedEvent extends ScanEvent {
  ScanFailedEvent(this.error);
  final String error;
}

/// Handle to a scan running on its own isolate.
class ScanWorker {
  ScanWorker._(this._isolate, this.events, this._control);

  final Isolate _isolate;
  final Stream<ScanEvent> events;
  final Completer<SendPort> _control;

  static Future<ScanWorker> start(ScanRequest request) async {
    final port = ReceivePort('wheelhouse-scan');
    final control = Completer<SendPort>();
    final controller = StreamController<ScanEvent>();
    port.listen((message) {
      if (message is SendPort) {
        control.complete(message);
      } else if (message is ScanEvent) {
        controller.add(message);
        if (message is ScanFinishedEvent || message is ScanFailedEvent) {
          port.close();
          unawaited(controller.close());
        }
      }
    });
    final isolate = await Isolate.spawn(
      _scanMain,
      (port.sendPort, request),
      debugName: 'wheelhouse-scan',
      onError: port.sendPort,
    );
    return ScanWorker._(isolate, controller.stream, control);
  }

  Future<void> cancel() async {
    if (!_control.isCompleted) return;
    (await _control.future).send('cancel');
  }

  void kill() => _isolate.kill(priority: Isolate.immediate);
}

Future<void> _scanMain((SendPort, ScanRequest) init) async {
  final (reply, request) = init;
  final token = CancellationToken();
  final inbox = ReceivePort();
  inbox.listen((m) {
    if (m == 'cancel') token.cancel();
  });
  reply.send(inbox.sendPort);

  DirectSqlExecutor? db;
  try {
    db = DirectSqlExecutor(openLibraryDatabase(request.dbPath, migrate: false));
    final engine = ScanEngine(db: db, artwork: ArtworkStore(Directory(request.artworkDir)));
    final summary = await engine.run(
      request,
      cancel: token,
      onProgress: (p) => reply.send(ScanProgressEvent(p)),
      onBatchCommitted: () => reply.send(ScanBatchEvent()),
    );
    reply.send(ScanFinishedEvent(summary));
  } catch (e, s) {
    reply.send(ScanFailedEvent('$e\n$s'));
  } finally {
    await db?.close();
    inbox.close();
  }
}
