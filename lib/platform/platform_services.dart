import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/logging.dart';
import '../data/models/library_models.dart';
import '../data/repositories/folder_repository.dart';
import '../library/music_app/music_app_import.dart';
import '../library/scanner/scan_models.dart';
import '../library/scanner/scan_service.dart';
import 'native_bridge.dart';

enum AudioAccess { granted, denied, permanentlyDenied, notRequired }

/// Platform-specific behaviour behind one facade, so the rest of the app is
/// platform-agnostic.
class PlatformServices {
  PlatformServices({this.native = const NativeBridge()});

  final NativeBridge native;
  final _log = AppLog.get('platform');

  bool get isDesktop => Platform.isMacOS || Platform.isWindows || Platform.isLinux;
  bool get isApple => Platform.isMacOS || Platform.isIOS;

  /// Whether users add folders explicitly (Android uses MediaStore and only
  /// offers folder filters).
  bool get supportsFolderRoots => !Platform.isAndroid;

  /// Playlists, ratings and play counts can be imported from the Music app.
  bool get supportsMusicAppImport => Platform.isMacOS;

  /// Reads the Music app library (macOS). Null where unsupported; throws
  /// [MusicAppUnavailable] when access is denied or no library exists.
  Future<MusicAppSnapshot?> readMusicAppLibrary() async {
    final map = await native.musicAppLibrary();
    return map == null ? null : MusicAppSnapshot.fromMap(map);
  }

  String get platformName => Platform.isMacOS
      ? 'macOS'
      : Platform.isWindows
          ? 'Windows'
          : Platform.isIOS
              ? 'iOS'
              : Platform.isAndroid
                  ? 'Android'
                  : Platform.operatingSystem;

  // ------------------------------------------------------------ permissions

  Future<AudioAccess> audioAccess({bool request = false}) async {
    if (!Platform.isAndroid) return AudioAccess.notRequired;
    // READ_MEDIA_AUDIO on Android 13+, READ_EXTERNAL_STORAGE before.
    final permissions = [Permission.audio, Permission.storage];
    for (final perm in permissions) {
      var status = await perm.status;
      if (status.isGranted || status.isLimited) return AudioAccess.granted;
      if (request) {
        status = await perm.request();
        if (status.isGranted || status.isLimited) return AudioAccess.granted;
        if (status.isPermanentlyDenied) return AudioAccess.permanentlyDenied;
      }
    }
    return AudioAccess.denied;
  }

  Future<void> openPermissionSettings() => openAppSettings();

  /// Android 13+ needs POST_NOTIFICATIONS for the media notification.
  Future<void> requestNotificationPermission() async {
    if (!Platform.isAndroid) return;
    final s = await Permission.notification.status;
    if (!s.isGranted && !s.isPermanentlyDenied) await Permission.notification.request();
  }

  // ----------------------------------------------------------------- folders

  /// Folders added automatically on first launch where the platform permits.
  Future<List<String>> automaticFolders() async {
    final out = <String>[];
    try {
      if (Platform.isMacOS) {
        final music = await native.musicDirectory();
        if (music != null && Directory(music).existsSync()) out.add(music);
      } else if (Platform.isWindows) {
        final profile = Platform.environment['USERPROFILE'];
        if (profile != null) {
          final music = p.join(profile, 'Music');
          if (Directory(music).existsSync()) out.add(music);
        }
      } else if (Platform.isIOS) {
        // Files copied in via Finder/Files app (UIFileSharingEnabled).
        out.add((await getApplicationDocumentsDirectory()).path);
      } else if (Platform.isLinux) {
        final home = Platform.environment['HOME'];
        if (home != null && Directory(p.join(home, 'Music')).existsSync()) out.add(p.join(home, 'Music'));
      }
    } catch (e) {
      _log.warning('Automatic folder discovery failed', e);
    }
    return out;
  }

  /// Opens the system folder picker and registers the result as a root.
  /// Returns the folder id, or null if cancelled / unsupported.
  Future<int?> pickAndAddFolder(FolderRepository folders) async {
    PickedFolder? picked;
    if (Platform.isWindows || Platform.isLinux) {
      final path = await fs.getDirectoryPath(confirmButtonText: 'Add to Library');
      if (path != null) picked = PickedFolder(path: path);
    } else {
      picked = await native.pickFolder();
    }
    if (picked == null) return null;
    return folders.addRoot(
      picked.path,
      bookmark: picked.bookmark,
      platformUri: picked.platformUri,
      displayName: picked.displayName,
      kind: FolderKind.user,
    );
  }

  /// Android: restrict the system music library to a chosen folder.
  bool get supportsFolderFilters => Platform.isAndroid;

  Future<int?> pickAndAddFolderFilter(FolderRepository folders) async {
    final picked = await native.pickFolder();
    if (picked == null) return null;
    return folders.addRoot(picked.path,
        kind: FolderKind.mediaStore, platformUri: picked.platformUri, displayName: picked.displayName);
  }

  Future<bool> pickAndAddExclusion(FolderRepository folders) async {
    final picked = await native.pickFolder();
    if (picked == null) return false;
    await folders.addExclusion(picked.path);
    return true;
  }

  /// Adds dropped folders/files (desktop drag-and-drop). Files add their
  /// parent folder.
  Future<int> addDroppedPaths(FolderRepository folders, List<String> paths) async {
    var added = 0;
    for (final raw in paths) {
      var path = raw;
      if (FileSystemEntity.isFileSync(path)) path = p.dirname(path);
      if (!FileSystemEntity.isDirectorySync(path)) continue;
      final bookmark = Platform.isMacOS ? await native.createBookmark(path) : null;
      await folders.addRoot(path, bookmark: bookmark);
      added++;
    }
    return added;
  }

  /// Re-acquires sandbox access to bookmarked folders (macOS/iOS).
  Future<void> restoreFolderAccess(List<LibraryFolder> list, FolderRepository folders) async {
    if (!isApple) return;
    final withBookmarks = [
      for (final f in list)
        if (f.bookmark != null && !f.excluded) (f.id, f.bookmark!),
    ];
    final resolved = await native.resolveBookmarks([
      for (final (id, data) in withBookmarks) (id, Uint8List.fromList(data)),
    ]);
    for (final r in resolved) {
      if (!r.ok) _log.warning('Bookmark for folder ${r.id} could not be resolved');
      final refreshed = r.refreshed;
      if (refreshed != null) await folders.updateBookmark(r.id, refreshed);
    }
  }

  // ------------------------------------------------------- platform library

  PlatformMediaSource? mediaSource({
    required bool Function() includeNonMusic,
    bool Function() playProtected = _no,
    bool Function() streamCloud = _no,
    bool Function() includeMusicApp = _no,
    Future<List<String>> Function()? indexedRoots,
  }) {
    if (Platform.isMacOS) return _MusicAppSource(native, includeMusicApp, indexedRoots ?? () async => const []);
    if (Platform.isAndroid) return _MediaStoreSource(this, includeNonMusic);
    if (Platform.isIOS) return _AppleLibrarySource(native, playProtected, streamCloud);
    return null;
  }
}

class _MediaStoreSource implements PlatformMediaSource {
  _MediaStoreSource(this.platform, this.includeNonMusic);
  final PlatformServices platform;
  final bool Function() includeNonMusic;

  @override
  Future<({List<ExternalMediaItem> items, List<String> sources})?> fetch() async {
    if (await platform.audioAccess() != AudioAccess.granted) return null;
    final rows = await platform.native.mediaStoreQuery(includeNonMusic: includeNonMusic());
    return (
      items: [for (final r in rows) ExternalMediaItem.fromMap(r)],
      sources: const ['media_store'],
    );
  }
}

bool _no() => false;

/// macOS: songs from the Music app library (incl. Apple Music subscription
/// songs), played through the Music app. When the setting is off the source
/// still reports `music_app`, so previously listed songs are retired.
class _MusicAppSource implements PlatformMediaSource {
  _MusicAppSource(this.native, this.enabled, this.indexedRoots);
  final NativeBridge native;
  final bool Function() enabled;
  final Future<List<String>> Function() indexedRoots;

  @override
  Future<({List<ExternalMediaItem> items, List<String> sources})?> fetch() async {
    if (!enabled()) return (items: const <ExternalMediaItem>[], sources: const ['music_app']);
    final rows = await native.musicAppItems(indexedRoots: await indexedRoots());
    return (
      items: [for (final r in rows) ExternalMediaItem.fromMap(r)],
      sources: const ['music_app'],
    );
  }
}

class _AppleLibrarySource implements PlatformMediaSource {
  _AppleLibrarySource(this.native, this.playProtected, this.streamCloud);
  final NativeBridge native;
  final bool Function() playProtected;
  final bool Function() streamCloud;

  @override
  Future<({List<ExternalMediaItem> items, List<String> sources})?> fetch() async {
    if (await native.mediaLibraryStatus() != 'authorized') return null;
    final rows = await native.mediaLibraryItems(playProtected: playProtected(), streamCloud: streamCloud());
    return (
      items: [for (final r in rows) ExternalMediaItem.fromMap(r)],
      sources: const ['ios_library'],
    );
  }
}
