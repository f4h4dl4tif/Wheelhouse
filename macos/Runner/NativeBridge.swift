import Cocoa
import FlutterMacOS
import iTunesLibrary

/// macOS side of the `app.wheelhouse/native` channel: folder picking and
/// security-scoped bookmarks so the sandboxed app keeps access to user
/// folders (including external drives) across launches.
final class NativeBridge {
  private let channel: FlutterMethodChannel
  /// URLs we are accessing for the lifetime of the process.
  private var accessed: [URL] = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app.wheelhouse/native", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  deinit {
    accessed.forEach { $0.stopAccessingSecurityScopedResource() }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "pickFolder":
      pickFolder(result: result)
    case "resolveBookmarks":
      resolveBookmarks(call.arguments as? [[String: Any]] ?? [], result: result)
    case "createBookmark":
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
        result(FlutterError(code: "bad_args", message: "path required", details: nil))
        return
      }
      result(bookmark(for: URL(fileURLWithPath: path)).map { FlutterStandardTypedData(bytes: $0) })
    case "musicDirectory":
      result(musicDirectory())
    case "musicAppLibrary":
      readMusicAppLibrary(result: result)
    case "musicAppItems":
      let args = call.arguments as? [String: Any] ?? [:]
      let roots = args["indexedRoots"] as? [String] ?? []
      DispatchQueue.global(qos: .userInitiated).async {
        let items = MusicAppCatalog.shared.items(skippingFilesUnder: roots)
        DispatchQueue.main.async { result(items) }
      }
    case "artwork":
      let args = call.arguments as? [String: Any] ?? [:]
      let key = args["key"] as? String ?? ""
      DispatchQueue.global(qos: .userInitiated).async {
        let data = MusicAppCatalog.shared.artwork(key: key)
        DispatchQueue.main.async { result(data.map { FlutterStandardTypedData(bytes: $0) }) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func pickFolder(result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = false
    panel.prompt = "Add to Library"
    panel.message = "Choose a folder of music. Files stay where they are; Wheelhouse only reads them."
    let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      guard response == .OK, let url = panel.url, let self = self else {
        result(nil)
        return
      }
      if url.startAccessingSecurityScopedResource() { self.accessed.append(url) }
      var map: [String: Any] = ["path": url.path, "name": url.lastPathComponent]
      if let data = self.bookmark(for: url) { map["bookmark"] = FlutterStandardTypedData(bytes: data) }
      result(map)
    }
    if let window = NSApp.keyWindow {
      panel.beginSheetModal(for: window, completionHandler: completion)
    } else {
      completion(panel.runModal())
    }
  }

  private func bookmark(for url: URL) -> Data? {
    try? url.bookmarkData(
      options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
      includingResourceValuesForKeys: nil,
      relativeTo: nil)
  }

  private func resolveBookmarks(_ items: [[String: Any]], result: @escaping FlutterResult) {
    var out: [[String: Any]] = []
    for item in items {
      guard let id = item["id"] as? Int, let typed = item["bookmark"] as? FlutterStandardTypedData else { continue }
      var stale = false
      do {
        let url = try URL(
          resolvingBookmarkData: typed.data,
          options: [.withSecurityScope],
          relativeTo: nil,
          bookmarkDataIsStale: &stale)
        let ok = url.startAccessingSecurityScopedResource()
        if ok { accessed.append(url) }
        var entry: [String: Any] = ["id": id, "path": url.path, "ok": ok]
        if stale, let fresh = bookmark(for: url) { entry["refreshed"] = FlutterStandardTypedData(bytes: fresh) }
        out.append(entry)
      } catch {
        // The volume may be disconnected; the scanner marks its tracks offline.
        out.append(["id": id, "path": "", "ok": false])
      }
    }
    result(out)
  }

  /// With the `assets.music.read-only` entitlement the container's Music
  /// folder is a link to the user's real ~/Music.
  private func musicDirectory() -> String? {
    guard let url = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first else { return nil }
    return url.resolvingSymlinksInPath().path
  }

  // MARK: - Music app library (playlists, ratings, play counts)

  /// Reads the Music app's library through the iTunesLibrary framework
  /// (read-only; needs the `assets.music.read-only` entitlement and the
  /// user's Media & Apple Music permission). Returns plain values so the
  /// Dart importer can match items to indexed files by path.
  private func readMusicAppLibrary(result: @escaping FlutterResult) {
    DispatchQueue.global(qos: .userInitiated).async {
      let library: ITLibrary
      do {
        library = try ITLibrary(apiVersion: "1.1", options: .none)
      } catch {
        let ns = error as NSError
        DispatchQueue.main.async {
          result(FlutterError(code: "unavailable", message: ns.localizedDescription, details: ns.code))
        }
        return
      }
      func pid(_ n: NSNumber) -> String { String(n.uint64Value, radix: 16) }

      var tracks: [[String: Any]] = []
      tracks.reserveCapacity(library.allMediaItems.count)
      for item in library.allMediaItems {
        // Audio only: songs and kinds that are commonly music (unknown).
        guard item.mediaKind == .kindSong || item.mediaKind == .kindUnknown else { continue }
        var t: [String: Any] = [
          "id": pid(item.persistentID),
          "title": item.title,
          "durationMs": item.totalTime,
          "plays": item.playCount,
          "rating": item.isRatingComputed ? 0 : item.rating,
          "protected": item.isDRMProtected,
          "cloud": item.isCloud,
        ]
        if let artist = item.artist?.name { t["artist"] = artist }
        if let url = item.location, url.isFileURL { t["path"] = url.path }
        if let played = item.lastPlayedDate { t["lastPlayed"] = Int(played.timeIntervalSince1970 * 1000) }
        tracks.append(t)
      }

      var playlists: [[String: Any]] = []
      var loved: [String] = []
      for p in library.allPlaylists {
        if p.distinguishedKind == .kindLovedSongs {
          loved = p.items.map { pid($0.persistentID) }
          continue
        }
        if p.isPrimary || p.distinguishedKind != .kindNone || !p.isVisible { continue }
        let kind: String
        switch p.kind {
        case .regular: kind = "regular"
        case .smart: kind = "smart"
        case .folder: kind = "folder"
        default: continue  // Genius playlists and mixes are not user content.
        }
        var entry: [String: Any] = [
          "id": pid(p.persistentID),
          "name": p.name,
          "kind": kind,
          "items": kind == "folder" ? [] : p.items.map { pid($0.persistentID) },
        ]
        if let parent = p.parentID { entry["parent"] = pid(parent) }
        playlists.append(entry)
      }
      var payload: [String: Any] = ["tracks": tracks, "playlists": playlists, "loved": loved]
      // Recent Music versions keep Favourites out of iTunesLibrary; read
      // them through Music's (read-only) scripting interface instead.
      let favorites = MusicFavorites.read()
      payload["favorites"] = favorites.ids.map { String(UInt64($0, radix: 16) ?? 0, radix: 16) }
      if let error = favorites.error { payload["favoritesError"] = error }
      DispatchQueue.main.async { result(payload) }
    }
  }
}

/// Reads the persistent ids of songs marked Favourite in the Music app via
/// Apple Events. Needs the `scripting-targets` entitlement for
/// `com.apple.Music.library.read` (read-only) and the user's Automation
/// consent. Music is launched hidden if needed and quit again afterwards.
enum MusicFavorites {
  static let bundleID = "com.apple.Music"

  static func read() -> (ids: [String], error: String?) {
    var launched: NSRunningApplication?
    if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
      guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
        return ([], "notFound")
      }
      let config = NSWorkspace.OpenConfiguration()
      config.activates = false
      config.hides = true
      config.addsToRecentItems = false
      let done = DispatchSemaphore(value: 0)
      NSWorkspace.shared.openApplication(at: url, configuration: config) { app, _ in
        launched = app
        done.signal()
      }
      _ = done.wait(timeout: .now() + 20)
    }
    defer { launched?.terminate() }

    // Ask for (or check) Automation consent. Blocks this background thread
    // while the system prompt is up. procNotFound while Music starts up.
    let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
    var status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
    var tries = 0
    while status == OSStatus(procNotFound), tries < 40 {
      Thread.sleep(forTimeInterval: 0.25)
      tries += 1
      status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
    }
    if status == OSStatus(errAEEventNotPermitted) { return ([], "denied") }
    if status != noErr { return ([], "error \(status)") }

    // "favorited" on current Music, "loved" on older versions.
    for term in ["favorited", "loved"] {
      let source = "tell application id \"\(bundleID)\" to get persistent ID of " +
        "(every track whose \(term) is true)"
      guard let script = NSAppleScript(source: source) else { continue }
      var error: NSDictionary?
      let result = script.executeAndReturnError(&error)
      if let error = error {
        let code = (error[NSAppleScript.errorNumber] as? Int) ?? 0
        NSLog("MusicFavorites: script error %@", error)
        if code == -1743 { return ([], "denied") }
        // Music answers "no such object" (-1728) instead of an empty list
        // when no track matches, i.e. the user has no favourites.
        if code == -1728 { return ([], nil) }
        if code == -2741 || code == -2753 { continue }  // term unknown: try the older one
        return ([], "error \(code)")
      }
      if result.descriptorType == typeAEList {
        guard result.numberOfItems > 0 else { return ([], nil) }
        return ((1...result.numberOfItems).compactMap { result.atIndex($0)?.stringValue }, nil)
      }
      return (result.stringValue.map { [$0] } ?? [], nil)
    }
    return ([], "unsupported")
  }
}

/// The Music app's library as Wheelhouse library entries (macOS).
///
/// Every song Music knows about, including Apple Music subscription and
/// cloud songs that have no readable file, becomes an entry with the URI
/// `musicapp://library/<persistentID hex>`; those play through the Music
/// app (MusicAppPlayer.swift). Songs whose file already lies in a folder
/// Wheelhouse indexes are skipped, so they are not listed twice.
final class MusicAppCatalog {
  static let shared = MusicAppCatalog()
  private let lock = NSLock()
  private var library: ITLibrary?
  private var byID: [UInt64: ITLibMediaItem] = [:]

  private func load() throws -> ITLibrary {
    if let lib = library {
      _ = lib.reloadData()
      byID = Dictionary(lib.allMediaItems.map { ($0.persistentID.uint64Value, $0) }, uniquingKeysWith: { a, _ in a })
      return lib
    }
    let lib = try ITLibrary(apiVersion: "1.1", options: .none)
    library = lib
    byID = Dictionary(lib.allMediaItems.map { ($0.persistentID.uint64Value, $0) }, uniquingKeysWith: { a, _ in a })
    return lib
  }

  func items(skippingFilesUnder roots: [String]) -> [[String: Any]] {
    lock.lock()
    defer { lock.unlock() }
    guard let lib = try? load() else { return [] }
    let prefixes = roots.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
    var out: [[String: Any]] = []
    for item in lib.allMediaItems {
      guard item.mediaKind == .kindSong || item.mediaKind == .kindUnknown else { continue }
      if let url = item.location, url.isFileURL {
        let path = url.path
        if prefixes.contains(where: { path.hasPrefix($0) }), FileManager.default.fileExists(atPath: path) {
          continue  // indexed from the file itself
        }
      }
      let pid = String(item.persistentID.uint64Value, radix: 16)
      let modified = item.modifiedDate ?? item.addedDate ?? Date(timeIntervalSince1970: 0)
      var map: [String: Any] = [
        "source": "music_app",
        "uri": "musicapp://library/\(pid)",
        "title": item.title.isEmpty ? "Untitled" : item.title,
        "durationMs": item.totalTime,
        "modifiedMs": Int(modified.timeIntervalSince1970 * 1000),
      ]
      if let v = item.artist?.name { map["artist"] = v }
      if let v = item.album.title, !v.isEmpty { map["album"] = v }
      if let v = item.album.albumArtist, !v.isEmpty { map["albumArtist"] = v }
      if !item.genre.isEmpty { map["genre"] = item.genre }
      if !item.composer.isEmpty { map["composer"] = item.composer }
      if item.trackNumber > 0 { map["trackNumber"] = item.trackNumber }
      if item.album.discNumber > 0 { map["discNumber"] = item.album.discNumber }
      if item.year > 0 { map["year"] = item.year }
      if item.hasArtworkAvailable { map["artworkKey"] = "mac:\(pid)" }
      out.append(map)
    }
    return out
  }

  func artwork(key: String) -> Data? {
    guard key.hasPrefix("mac:"), let pid = UInt64(key.dropFirst(4), radix: 16) else { return nil }
    lock.lock()
    defer { lock.unlock() }
    if library == nil { _ = try? load() }
    guard let art = byID[pid]?.artwork else { return nil }
    if let data = art.imageData, art.imageDataFormat != .none { return data }
    guard let image = art.image, let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else { return art.imageData }
    return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88])
  }
}
