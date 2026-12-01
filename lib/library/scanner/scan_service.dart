import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/logging.dart';
import '../../data/models/library_models.dart';
import '../../data/repositories/folder_repository.dart';
import 'scan_models.dart';
import 'scan_worker.dart';

/// Supplies items from a platform media library (Android MediaStore, Apple
/// media library). Returns null when the platform has none or access is not
/// granted; the scanner then leaves those sources untouched.
abstract interface class PlatformMediaSource {
  Future<({List<ExternalMediaItem> items, List<String> sources})?> fetch();
}

class ScanStatus {
  const ScanStatus({this.running = false, this.progress, this.lastSummary, this.lastError});
  final bool running;
  final ScanProgress? progress;
  final ScanSummary? lastSummary;
  final String? lastError;

  ScanStatus copyWith({
    bool? running,
    ScanProgress? progress,
    ScanSummary? lastSummary,
    String? lastError,
    bool clearError = false,
  }) =>
      ScanStatus(
        running: running ?? this.running,
        progress: progress ?? this.progress,
        lastSummary: lastSummary ?? this.lastSummary,
        lastError: clearError ? null : (lastError ?? this.lastError),
      );
}

/// Owns library scans: single-flight, cancellable, coalescing repeat
/// requests, and broadcasting "library changed" so open lists refresh.
class ScanService {
  ScanService({
    required this.folders,
    required this.dbPath,
    required this.artworkDir,
    required this.hideDuplicates,
    required this.artworkLimitBytes,
    this.platformMedia,
    this.beforeScan,
  });

  final FolderRepository folders;
  final String dbPath;
  final String artworkDir;
  final bool Function() hideDuplicates;
  final int Function() artworkLimitBytes;
  final PlatformMediaSource? platformMedia;

  /// Hook to (re)acquire platform folder access before scanning, e.g.
  /// resolving security-scoped bookmarks on Apple platforms.
  final Future<void> Function(List<LibraryFolder> folders)? beforeScan;

  final _log = AppLog.get('scan');
  final ValueNotifier<ScanStatus> status = ValueNotifier(const ScanStatus());
  final StreamController<void> _changed = StreamController<void>.broadcast();

  /// Fires (throttled) while a scan commits batches and when it finishes.
  Stream<void> get libraryChanged => _changed.stream;

  ScanWorker? _worker;
  ({ScanTrigger trigger, bool force})? _queued;
  DateTime _lastChangeEmit = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isRunning => _worker != null;

  /// Starts a scan, or queues one to run after the current scan finishes.
  Future<void> scan({ScanTrigger trigger = ScanTrigger.manual, bool force = false}) async {
    if (_worker != null) {
      _queued = (trigger: trigger, force: force || (_queued?.force ?? false));
      return;
    }
    status.value = status.value.copyWith(
      running: true,
      progress: const ScanProgress(phase: ScanPhase.preparing),
      clearError: true,
    );
    try {
      final all = await folders.all();
      await beforeScan?.call(all);
      final roots = [
        for (final f in all)
          if (!f.excluded && (f.kind == FolderKind.user || f.kind == FolderKind.auto))
            ScanRoot(folderId: f.id, path: f.path),
      ];
      final exclusions = [for (final f in all) if (f.excluded) f.path];
      final includeFilters = [
        for (final f in all)
          if (!f.excluded && f.kind == FolderKind.mediaStore) f.path,
      ];
      final external = await platformMedia?.fetch();
      final request = ScanRequest(
        dbPath: dbPath,
        artworkDir: artworkDir,
        roots: roots,
        exclusions: exclusions,
        trigger: trigger,
        hideDuplicates: hideDuplicates(),
        artworkLimitBytes: artworkLimitBytes(),
        externalItems: external?.items,
        externalSources: external?.sources ?? const [],
        forceRescan: force,
        includeFilters: includeFilters,
      );
      _log.info('Scan started (${trigger.name}): ${roots.length} folders, '
          '${external?.items.length ?? 0} platform items');
      final worker = await ScanWorker.start(request);
      _worker = worker;
      await for (final event in worker.events) {
        switch (event) {
          case ScanProgressEvent(:final progress):
            status.value = status.value.copyWith(progress: progress);
          case ScanBatchEvent():
            _emitChanged(throttle: true);
          case ScanFinishedEvent(:final summary):
            _log.info('Scan ${summary.status}: +${summary.added} ~${summary.updated} '
                '→${summary.moved} -${summary.removed} offline ${summary.offline} '
                'errors ${summary.errors} in ${summary.elapsed.inMilliseconds} ms');
            if (summary.errorSample != null) _log.warning('First scan error: ${summary.errorSample}');
            status.value = ScanStatus(lastSummary: summary);
            _emitChanged(throttle: false);
          case ScanFailedEvent(:final error):
            _log.severe('Scan failed', error);
            status.value = ScanStatus(lastSummary: status.value.lastSummary, lastError: error.split('\n').first);
        }
      }
    } catch (e, s) {
      _log.severe('Scan could not start', e, s);
      status.value = ScanStatus(lastSummary: status.value.lastSummary, lastError: '$e');
    } finally {
      _worker = null;
      if (status.value.running) status.value = status.value.copyWith(running: false);
    }
    final next = _queued;
    _queued = null;
    if (next != null) await scan(trigger: next.trigger, force: next.force);
  }

  Future<void> cancel() async {
    _queued = null;
    await _worker?.cancel();
  }

  void _emitChanged({required bool throttle}) {
    final now = DateTime.now();
    if (throttle && now.difference(_lastChangeEmit).inMilliseconds < 1500) return;
    _lastChangeEmit = now;
    _changed.add(null);
  }

  /// Lets non-scan writers (purge, visibility changes) notify listeners.
  void notifyLibraryChanged() => _changed.add(null);

  Future<void> dispose() async {
    await cancel();
    _worker?.kill();
    await _changed.close();
    status.dispose();
  }
}
