import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// Structured, local-only logging.
///
/// Records go to the debug console in debug builds and into a bounded
/// in-memory ring buffer that the Diagnostics screen can display. Nothing is
/// ever written to the network: Wheelhouse has no telemetry.
class AppLog {
  AppLog._();

  static const int _capacity = 600;
  static final ListQueue<LogRecord> _buffer = ListQueue<LogRecord>(_capacity);
  static bool _configured = false;

  /// Records captured since launch, oldest first.
  static List<LogRecord> get recent => List.unmodifiable(_buffer);

  static void configure({Level level = Level.INFO}) {
    if (_configured) return;
    _configured = true;
    hierarchicalLoggingEnabled = true;
    Logger.root.level = kDebugMode ? Level.FINE : level;
    Logger.root.onRecord.listen((record) {
      if (_buffer.length == _capacity) _buffer.removeFirst();
      _buffer.addLast(record);
      if (kDebugMode) {
        final error = record.error == null ? '' : ' | ${record.error}';
        debugPrint(
          '[${record.level.name}] ${record.loggerName}: ${record.message}$error',
        );
        if (record.stackTrace != null && record.level >= Level.SEVERE) {
          debugPrint(record.stackTrace.toString());
        }
      }
    });
  }

  static Logger get(String name) => Logger(name);
}
