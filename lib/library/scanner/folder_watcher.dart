import 'dart:async';
import 'dart:io';

import '../../core/logging.dart';
import '../metadata/metadata_extractor.dart';

/// Watches library roots on desktop platforms (FSEvents on macOS,
/// ReadDirectoryChangesW on Windows) and requests a debounced incremental
/// rescan when audio files change. Mobile platforms do not support recursive
/// directory watching; they rescan on launch/resume instead.
class FolderWatcher {
  FolderWatcher({required this.onChange, this.debounce = const Duration(seconds: 4)});

  final void Function() onChange;
  final Duration debounce;
  final _log = AppLog.get('watch');
  final Map<String, StreamSubscription<FileSystemEvent>> _subs = {};
  Timer? _timer;

  static bool get supported => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  void watch(Iterable<String> roots) {
    if (!supported) return;
    final wanted = roots.toSet();
    for (final path in _subs.keys.toList()) {
      if (!wanted.contains(path)) _subs.remove(path)?.cancel();
    }
    for (final path in wanted) {
      if (_subs.containsKey(path)) continue;
      final dir = Directory(path);
      if (!dir.existsSync()) continue;
      try {
        _subs[path] = dir.watch(recursive: true).listen(
          (event) {
            final relevant = event.isDirectory || isIndexedAudioFile(event.path) ||
                event is FileSystemMoveEvent;
            if (relevant) _schedule();
          },
          onError: (Object e) => _log.warning('Watch error on $path: $e'),
          cancelOnError: false,
        );
      } on FileSystemException catch (e) {
        _log.warning('Cannot watch $path: ${e.message}');
      }
    }
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(debounce, onChange);
  }

  Future<void> dispose() async {
    _timer?.cancel();
    for (final s in _subs.values) {
      await s.cancel();
    }
    _subs.clear();
  }
}
