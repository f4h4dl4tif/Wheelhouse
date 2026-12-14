import Cocoa
import FlutterMacOS

/// A borderless, transparent window: only the device itself is visible on
/// the desktop. The window's shadow follows the device's outline.
class MainFlutterWindow: NSWindow {
  private var nativeBridge: NativeBridge?
  private var musicAppPlayer: MusicAppPlayer?
  private var deviceWindow: DeviceWindowChannel?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    flutterViewController.backgroundColor = .clear
    let windowFrame = self.frame
    self.contentViewController = flutterViewController

    styleMask = [.borderless, .miniaturizable]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    // macOS lets clicks fall through nearly transparent parts of a
    // non-opaque window; a glass device is nearly transparent everywhere.
    ignoresMouseEvents = false
    isMovableByWindowBackground = false
    collectionBehavior.insert(.fullScreenPrimary)
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    nativeBridge = NativeBridge(messenger: flutterViewController.engine.binaryMessenger)
    musicAppPlayer = MusicAppPlayer(messenger: flutterViewController.engine.binaryMessenger)
    deviceWindow = DeviceWindowChannel(window: self, messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  // Keep the standard window shortcuts working without a title bar.
  override func performClose(_ sender: Any?) {
    if delegate?.windowShouldClose?(self) ?? true { close() }
  }

  override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
}

/// `app.wheelhouse/window`: physical screen size (to show the device at its
/// real size) and the native Liquid Glass body.
///
/// The glass lives in its own click-through window, attached just behind
/// the device window. Inside the device window, the system glass view kept
/// the mouse from reaching the click wheel.
final class DeviceWindowChannel {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private var glassWindow: NSWindow?
  private var glass: NSView?
  /// Glass rect in Flutter coordinates (top-left origin), kept to follow resizes.
  private var glassRect: NSRect?
  private var resizeObserver: NSObjectProtocol?

  init(window: NSWindow, messenger: FlutterBinaryMessenger) {
    self.window = window
    channel = FlutterMethodChannel(name: "app.wheelhouse/window", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    resizeObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResizeNotification, object: window, queue: .main
    ) { [weak self] _ in self?.layoutGlass() }
  }

  deinit {
    if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "pointsPerMillimeter":
      result(pointsPerMillimeter())
    case "setGlass":
      setGlass(call.arguments as? [String: Any])
      result(nil)
    case "refreshShadow":
      window?.invalidateShadow()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Points per physical millimetre on the screen the window is on.
  private func pointsPerMillimeter() -> Double? {
    guard let screen = window?.screen ?? NSScreen.main,
          let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    else { return nil }
    let mm = CGDisplayScreenSize(CGDirectDisplayID(number.uint32Value))
    guard mm.width > 0 else { return nil }
    return Double(screen.frame.width / mm.width)
  }

  /// Places (or removes) the glass body. Rect is in Flutter coordinates
  /// (origin top-left, logical points).
  private func setGlass(_ args: [String: Any]?) {
    guard let window else { return }
    guard let args, args["enabled"] as? Bool == true,
          let x = args["x"] as? Double, let y = args["y"] as? Double,
          let w = args["w"] as? Double, let h = args["h"] as? Double
    else {
      removeGlass()
      return
    }
    let radius = CGFloat(args["radius"] as? Double ?? 0)
    let dark = args["dark"] as? Bool ?? false

    if glassWindow == nil {
      let gw = NSWindow(contentRect: window.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      gw.isOpaque = false
      gw.backgroundColor = .clear
      gw.hasShadow = false
      gw.ignoresMouseEvents = true
      gw.isReleasedWhenClosed = false
      gw.collectionBehavior = [.transient, .ignoresCycle]
      let content = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
      gw.contentView = content

      let view: NSView
      if #available(macOS 26.0, *) {
        let g = NSGlassEffectView()
        g.style = .regular
        view = g
      } else {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        view = v
      }
      content.addSubview(view)
      glass = view
      glassWindow = gw
      window.addChildWindow(gw, ordered: .below)
    }
    guard let glass, let glassWindow else { return }
    glassRect = NSRect(x: x, y: y, width: w, height: h)
    glass.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    glassWindow.appearance = glass.appearance
    if #available(macOS 26.0, *), let g = glass as? NSGlassEffectView {
      g.cornerRadius = radius
    } else {
      glass.layer?.cornerRadius = radius
      glass.layer?.masksToBounds = true
    }
    layoutGlass()
    window.invalidateShadow()
  }

  /// Keeps the glass window exactly behind the device window.
  private func layoutGlass() {
    guard let window, let glassWindow, let glass, let rect = glassRect else { return }
    glassWindow.setFrame(window.frame, display: false)
    let height = window.frame.height
    glass.frame = NSRect(x: rect.minX, y: height - rect.minY - rect.height, width: rect.width, height: rect.height)
  }

  private func removeGlass() {
    if let glassWindow {
      window?.removeChildWindow(glassWindow)
      glassWindow.orderOut(nil)
    }
    glassWindow = nil
    glass = nil
    glassRect = nil
    window?.invalidateShadow()
  }
}
