import Cocoa
import FlutterMacOS

/// Plays Music-library songs (including Apple Music subscription songs,
/// which no other app can decode) by remote-controlling the Music app over
/// Apple Events, using the `com.apple.Music.playback` scripting access group.
///
/// Channel `app.wheelhouse/music_app_player`: play(id, positionMs), pause,
/// resume, stop, seek(positionMs), setVolume(percent).
/// Events on `app.wheelhouse/music_app_player/events`, polled every 0.5 s
/// while active: state (playing | paused | stopped), id (persistent ID, lower
/// hex), positionMs, durationMs; or error (denied | notFound | <message>).
/// The queue itself lives in Dart (MusicAppEngine): Music plays one song at a
/// time with `play … with once`, so it never runs ahead of Wheelhouse.
final class MusicAppPlayer: NSObject, FlutterStreamHandler {
  static let bundleID = "com.apple.Music"
  private let channel: FlutterMethodChannel
  private let events: FlutterEventChannel
  private var sink: FlutterEventSink?
  private let queue = DispatchQueue(label: "app.wheelhouse.musicapp")
  private var timer: Timer?
  private var polling = false

  /// The player last used by Wheelhouse (for pausing Music when it quits).
  static weak var shared: MusicAppPlayer?
  /// Persistent ID (AppleScript form) of the last song Wheelhouse started.
  private var lastStartedID: String?

  /// Bumped by every command; a pending pause/stop check gives up when a
  /// newer command arrives.
  private let commandLock = NSLock()
  private var commandGeneration = 0
  private let checkQueue = DispatchQueue(label: "app.wheelhouse.musicapp.check")
  private lazy var pollScript: NSAppleScript? = {
    let s = NSAppleScript(source: """
      tell application id "\(Self.bundleID)"
        set pState to player state as text
        if pState is "stopped" then return {pState, 0, "", 0}
        set t to current track
        return {pState, player position, persistent ID of t, duration of t}
      end tell
      """)
    var compileError: NSDictionary?
    if s?.compileAndReturnError(&compileError) != true { NSLog("MusicAppPlayer: poll script did not compile: %@", compileError ?? [:]) }
    return s
  }()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app.wheelhouse/music_app_player", binaryMessenger: messenger)
    events = FlutterEventChannel(name: "app.wheelhouse/music_app_player/events", binaryMessenger: messenger)
    super.init()
    Self.shared = self
    events.setStreamHandler(self)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  func onListen(withArguments arguments: Any?, eventSink: @escaping FlutterEventSink) -> FlutterError? {
    sink = eventSink
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  // MARK: Commands

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let generation = nextGeneration()
    switch call.method {
    case "play":
      guard let hex = args["id"] as? String, let pid = UInt64(hex, radix: 16) else {
        result(FlutterError(code: "bad_args", message: "id required", details: nil))
        return
      }
      let position = Double(args["positionMs"] as? Int ?? 0) / 1000
      let id = String(format: "%016llX", pid)
      lastStartedID = id
      var source = "tell application id \"\(Self.bundleID)\"\n"
      source += "  play (first track whose persistent ID is \"\(id)\") with once\n"
      source += "end tell"
      // A streamed song refuses a position (-10006) until it has loaded, so
      // the start position is applied afterwards, retrying briefly.
      run(source, launch: true, then: position > 0 ? { Self.seekWhenReady(position) } : nil, result: result)
      startPolling()
    case "pause":
      run("tell application id \"\(Self.bundleID)\" to pause", result: result)
      ensureNotPlaying(command: "pause", generation: generation)
    case "resume":
      run("tell application id \"\(Self.bundleID)\" to play", result: result)
    case "stop":
      run("tell application id \"\(Self.bundleID)\" to stop", result: result)
      ensureNotPlaying(command: "stop", generation: generation)
      stopPolling()
    case "seek":
      let position = Double(args["positionMs"] as? Int ?? 0) / 1000
      run("tell application id \"\(Self.bundleID)\" to set player position to \(position)", result: result)
    case "setVolume":
      let v = max(0, min(100, args["percent"] as? Int ?? 100))
      run("tell application id \"\(Self.bundleID)\" to set sound volume to \(v)", result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func nextGeneration() -> Int {
    commandLock.lock()
    defer { commandLock.unlock() }
    commandGeneration += 1
    return commandGeneration
  }

  private func isCurrent(_ generation: Int) -> Bool {
    commandLock.lock()
    defer { commandLock.unlock() }
    return generation == commandGeneration
  }

  /// Music ignores a pause or stop that arrives while a streamed song is
  /// still loading, and starts playing once it has loaded. For a few seconds
  /// after one, check and repeat it, unless a newer command came in.
  private func ensureNotPlaying(command: String, generation: Int) {
    let check = NSAppleScript(source: "tell application id \"\(Self.bundleID)\" to get player state as text")
    let repeatIt = NSAppleScript(source: "tell application id \"\(Self.bundleID)\" to \(command)")
    checkQueue.async { [weak self] in
      for _ in 0..<16 {
        Thread.sleep(forTimeInterval: 0.5)
        guard let self, self.isCurrent(generation), Self.isRunning else { return }
        var error: NSDictionary?
        let state = check?.executeAndReturnError(&error).stringValue
        if state == "playing", self.isCurrent(generation) {
          NSLog("MusicAppPlayer: Music kept playing after %@; repeating it", command)
          repeatIt?.executeAndReturnError(nil)
        }
      }
    }
  }

  /// Called when Wheelhouse quits: pause Music if it is still playing the
  /// song Wheelhouse started, so the music stops with the app.
  func pauseIfPlayingOurSong() {
    guard let id = lastStartedID, Self.isRunning else { return }
    let script = NSAppleScript(source: """
      tell application id "\(Self.bundleID)"
        if player state is playing and persistent ID of current track is "\(id)" then pause
      end tell
      """)
    var error: NSDictionary?
    script?.executeAndReturnError(&error)
  }

  /// Runs a script on the serial queue. Only `play` may launch Music; the
  /// other commands are no-ops when Music is not running.
  private func run(_ source: String, launch: Bool = false, then after: (() -> Void)? = nil,
                   result: @escaping FlutterResult) {
    queue.async {
      if !Self.isRunning {
        guard launch else {
          DispatchQueue.main.async { result(nil) }
          return
        }
        if let error = Self.launchHidden() {
          DispatchQueue.main.async { result(FlutterError(code: error, message: error, details: nil)) }
          return
        }
      }
      var error: NSDictionary?
      NSAppleScript(source: source)?.executeAndReturnError(&error)
      if error == nil { after?() }
      DispatchQueue.main.async {
        if let error = error {
          let code = (error[NSAppleScript.errorNumber] as? Int) ?? 0
          let name = code == -1743 ? "denied" : (code == -1728 || code == -1719 ? "notFound" : "error \(code)")
          let message = error[NSAppleScript.errorMessage] as? String ?? name
          NSLog("MusicAppPlayer: %@ (%d)", message, code)
          result(FlutterError(code: name, message: message, details: code))
        } else {
          result(nil)
        }
      }
    }
  }

  /// Sets the player position once Music accepts it (up to ~8 s).
  static func seekWhenReady(_ seconds: Double) {
    let script = NSAppleScript(source: "tell application id \"\(bundleID)\" to set player position to \(seconds)")
    for _ in 0..<32 {
      var error: NSDictionary?
      script?.executeAndReturnError(&error)
      if error == nil { return }
      Thread.sleep(forTimeInterval: 0.25)
    }
    NSLog("MusicAppPlayer: could not set the start position")
  }

  static var isRunning: Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
  }

  /// Launches Music hidden and waits until it accepts Apple Events (asking
  /// for Automation consent the first time). Returns an error code or nil.
  static func launchHidden() -> String? {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return "notInstalled" }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    config.hides = true
    config.addsToRecentItems = false
    let done = DispatchSemaphore(value: 0)
    NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in done.signal() }
    _ = done.wait(timeout: .now() + 20)
    let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
    var status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
    var tries = 0
    while status == OSStatus(procNotFound), tries < 40 {
      Thread.sleep(forTimeInterval: 0.25)
      tries += 1
      status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
    }
    if status == OSStatus(errAEEventNotPermitted) { return "denied" }
    return status == noErr ? nil : "error \(status)"
  }

  // MARK: State polling

  private func startPolling() {
    guard timer == nil else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
  }

  private func stopPolling() {
    timer?.invalidate()
    timer = nil
  }

  private func poll() {
    guard !polling, sink != nil else { return }
    polling = true
    queue.async {
      var map: [String: Any] = ["state": "stopped"]
      if Self.isRunning, let script = self.pollScript {
        var error: NSDictionary?
        let r = script.executeAndReturnError(&error)
        if error == nil, r.numberOfItems >= 4 {
          map["state"] = r.atIndex(1)?.stringValue ?? "stopped"
          map["positionMs"] = Int((r.atIndex(2)?.doubleValue ?? 0) * 1000)
          if let id = r.atIndex(3)?.stringValue, let pid = UInt64(id, radix: 16) {
            map["id"] = String(pid, radix: 16)
          }
          map["durationMs"] = Int((r.atIndex(4)?.doubleValue ?? 0) * 1000)
        } else if let code = error?[NSAppleScript.errorNumber] as? Int, code == -1743 {
          map["error"] = "denied"
        }
      }
      DispatchQueue.main.async {
        self.polling = false
        self.sink?(map)
      }
    }
  }
}
