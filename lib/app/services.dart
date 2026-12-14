import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/repositories/folder_repository.dart';
import '../data/repositories/library_repository.dart';
import '../data/repositories/playlist_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/user_data_repository.dart';
import '../database/sql_executor.dart';
import '../library/artwork/artwork_repository.dart';
import '../library/scanner/folder_watcher.dart';
import '../library/scanner/scan_service.dart';
import '../platform/platform_services.dart';
import '../playback/media_session.dart';
import '../playback/playback_controller.dart';
import '../wheel/wheel_feedback.dart';
import 'settings_controller.dart';

/// Virtual backlight: dims the display after inactivity, like the originals.
class BacklightController extends ValueNotifier<bool> {
  BacklightController(this.timeoutSeconds) : super(true);
  int Function() timeoutSeconds;
  bool forcedOff = false;
  Timer? _timer;

  void poke() {
    if (forcedOff) return;
    if (!value) value = true;
    _timer?.cancel();
    final t = timeoutSeconds();
    if (t > 0) _timer = Timer(Duration(seconds: t), () => value = false);
  }

  void toggleForced() {
    forcedOff = !forcedOff;
    value = !forcedOff;
    if (!forcedOff) poke();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Every long-lived service, created once in bootstrap and injected into
/// the widget tree via [Services]. Nothing here depends on the theme.
class AppServices {
  AppServices({
    required this.db,
    required this.library,
    required this.playlists,
    required this.userData,
    required this.folders,
    required this.settingsRepo,
    required this.settings,
    required this.scanner,
    required this.playback,
    required this.artwork,
    required this.platform,
    required this.feedback,
    required this.backlight,
    required this.dataDirectory,
    this.watcher,
  });

  final SqlExecutor db;
  final LibraryRepository library;
  final PlaylistRepository playlists;
  final UserDataRepository userData;
  final FolderRepository folders;
  final SettingsRepository settingsRepo;
  final SettingsController settings;
  final ScanService scanner;
  final PlaybackController playback;
  final ArtworkRepository artwork;
  final PlatformServices platform;
  final WheelFeedback feedback;
  final BacklightController backlight;
  final FolderWatcher? watcher;
  final String dataDirectory;
  MediaSessionBridge? mediaSession;

  /// Theme being previewed in Settings › Theme (null = none).
  final ValueNotifier<String?> previewTheme = ValueNotifier(null);

  /// Colour being previewed in a colour list (null = none).
  final ValueNotifier<int?> previewVariant = ValueNotifier(null);

  /// Short on-screen notices ("Added to Up Next").
  final ValueNotifier<String?> toast = ValueNotifier(null);
  Timer? _toastTimer;

  void showToast(String message) {
    toast.value = message;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 1800), () => toast.value = null);
  }

  Future<void> dispose() async {
    _toastTimer?.cancel();
    await settings.flush();
    await playback.persist();
    await mediaSession?.dispose();
    await watcher?.dispose();
    await scanner.dispose();
    await playback.dispose();
    await feedback.dispose();
    artwork.dispose();
    backlight.dispose();
    await db.close();
  }
}

/// Injects [AppServices] into the widget tree.
class Services extends InheritedWidget {
  const Services({super.key, required this.services, required super.child});
  final AppServices services;

  static AppServices of(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<Services>();
    assert(s != null, 'No Services in context');
    return s!.services;
  }

  @override
  bool updateShouldNotify(Services oldWidget) => !identical(services, oldWidget.services);
}
