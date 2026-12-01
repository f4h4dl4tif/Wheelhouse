import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  /// Music plays Apple Music songs for Wheelhouse; stop it with the app.
  override func applicationWillTerminate(_ notification: Notification) {
    MusicAppPlayer.shared?.pauseIfPlayingOurSong()
    super.applicationWillTerminate(notification)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
