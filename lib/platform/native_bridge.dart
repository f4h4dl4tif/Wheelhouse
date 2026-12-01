import 'package:flutter/services.dart';

import '../core/logging.dart';

class PickedFolder {
  const PickedFolder({required this.path, this.bookmark, this.platformUri, this.displayName});
  final String path;
  final Uint8List? bookmark;
  final String? platformUri;
  final String? displayName;
}

class ResolvedBookmark {
  const ResolvedBookmark({required this.id, required this.path, required this.ok, this.refreshed});
  final int id;
  final String path;
  final bool ok;

  /// A fresh bookmark when the stored one was stale.
  final Uint8List? refreshed;
}

/// Dart side of the `app.wheelhouse/native` method channel. Native
/// implementations live in:
/// * android/app/src/main/kotlin/app/wheelhouse/wheelhouse/NativeBridge.kt
/// * ios/Runner/NativeBridge.swift
/// * macos/Runner/NativeBridge.swift
/// Every call degrades to null/empty when unimplemented on a platform.
class NativeBridge {
  const NativeBridge();
  static const _channel = MethodChannel('app.wheelhouse/native');

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      AppLog.get('native').warning('$method failed: ${e.code} ${e.message}');
      return null;
    }
  }

  /// Shows the platform folder picker. Apple platforms return a
  /// security-scoped bookmark; Android returns the SAF tree URI and the
  /// resolved filesystem path when it can be determined.
  Future<PickedFolder?> pickFolder() async {
    final r = await _call<Map<Object?, Object?>>('pickFolder');
    if (r == null || r['path'] == null) return null;
    return PickedFolder(
      path: r['path']! as String,
      bookmark: r['bookmark'] as Uint8List?,
      platformUri: r['uri'] as String?,
      displayName: r['name'] as String?,
    );
  }

  /// Resolves security-scoped bookmarks and starts accessing them for the
  /// lifetime of the process (Apple platforms).
  Future<List<ResolvedBookmark>> resolveBookmarks(List<(int, Uint8List)> bookmarks) async {
    if (bookmarks.isEmpty) return const [];
    final r = await _call<List<Object?>>('resolveBookmarks', [
      for (final (id, data) in bookmarks) {'id': id, 'bookmark': data},
    ]);
    return [
      for (final e in (r ?? const []).cast<Map<Object?, Object?>>())
        ResolvedBookmark(
          id: (e['id']! as num).toInt(),
          path: e['path'] as String? ?? '',
          ok: e['ok'] == true,
          refreshed: e['refreshed'] as Uint8List?,
        ),
    ];
  }

  /// Creates a bookmark for a path the app was granted (e.g. a Finder drop).
  Future<Uint8List?> createBookmark(String path) => _call<Uint8List>('createBookmark', {'path': path});

  /// The user's Music folder as reachable from the app (sandbox aware).
  Future<String?> musicDirectory() => _call<String>('musicDirectory');

  /// Android MediaStore audio rows.
  Future<List<Map<Object?, Object?>>> mediaStoreQuery({required bool includeNonMusic}) async {
    final r = await _call<List<Object?>>('mediaStoreQuery', {'includeNonMusic': includeNonMusic});
    return (r ?? const []).cast<Map<Object?, Object?>>();
  }

  /// Apple media library authorisation: notDetermined | denied | restricted | authorized.
  Future<String?> mediaLibraryStatus() => _call<String>('mediaLibraryStatus');
  Future<String?> requestMediaLibrary() => _call<String>('requestMediaLibrary');
  /// [playProtected]/[streamCloud] decide whether songs without a file
  /// (subscription/DRM, not downloaded) are indexed as playable through the
  /// system music player or as unavailable.
  Future<List<Map<Object?, Object?>>> mediaLibraryItems({bool playProtected = false, bool streamCloud = false}) async {
    final r = await _call<List<Object?>>(
        'mediaLibraryItems', {'playProtected': playProtected, 'streamCloud': streamCloud});
    return (r ?? const []).cast<Map<Object?, Object?>>();
  }

  /// macOS: Music app library songs as library entries, skipping songs whose
  /// file lies under one of [indexedRoots] (those are indexed from the file).
  Future<List<Map<Object?, Object?>>> musicAppItems({required List<String> indexedRoots}) async {
    final r = await _call<List<Object?>>('musicAppItems', {'indexedRoots': indexedRoots});
    return (r ?? const []).cast<Map<Object?, Object?>>();
  }

  /// Artwork bytes for lazy keys (`ms:<albumId>`, `ios:<persistentId>`, `mac:<persistentId>`).
  Future<Uint8List?> artwork(String key, {int size = 600}) =>
      _call<Uint8List>('artwork', {'key': key, 'size': size});

  /// The Music app library on macOS (tracks, playlists, Loved ids) as read
  /// by the iTunesLibrary framework. Throws [MusicAppUnavailable] when the
  /// library cannot be opened (permission denied, no library).
  Future<Map<Object?, Object?>?> musicAppLibrary() async {
    try {
      return await _channel.invokeMethod<Map<Object?, Object?>>('musicAppLibrary');
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      AppLog.get('native').warning('musicAppLibrary failed: ${e.code} ${e.message}');
      throw MusicAppUnavailable(e.message ?? e.code);
    }
  }
}

class MusicAppUnavailable implements Exception {
  const MusicAppUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}
