import Cocoa
import FlutterMacOS

/// A borderless, transparent window: only the device itself is visible on
/// the desktop. The window's shadow follows the device's outline.
class MainFlutterWindow: NSWindow {
  private var nativeBridge: NativeBridge?
  private var musicAppPlayer: MusicAppPlayer?
  private var deviceWindow: DeviceWindowChannel?
  private var flutterController: FlutterViewController?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    flutterViewController.backgroundColor = .clear
    flutterController = flutterViewController
    let windowFrame = self.frame

    // A plain container holds the Liquid Glass layer beneath Flutter's view,
    // so the glass shows through the transparent parts of the device.
    let container = NSView(frame: NSRect(origin: .zero, size: windowFrame.size))
    container.wantsLayer = true
    container.autoresizesSubviews = true
    let flutterView = flutterViewController.view
    flutterView.frame = container.bounds
    flutterView.autoresizingMask = [.width, .height]
    container.addSubview(flutterView)
    self.contentView = container

    styleMask = [.borderless, .miniaturizable]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isMovableByWindowBackground = false
    collectionBehavior.insert(.fullScreenPrimary)
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    nativeBridge = NativeBridge(messenger: flutterViewController.engine.binaryMessenger)
    musicAppPlayer = MusicAppPlayer(messenger: flutterViewController.engine.binaryMessenger)
    deviceWindow = DeviceWindowChannel(
      window: self, container: container, flutterView: flutterView,
      messenger: flutterViewController.engine.binaryMessenger)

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
final class DeviceWindowChannel {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private weak var container: NSView?
  private weak var flutterView: NSView?
  private var glass: NSView?

  init(window: NSWindow, container: NSView, flutterView: NSView, messenger: FlutterBinaryMessenger) {
    self.window = window
    self.container = container
    self.flutterView = flutterView
    channel = FlutterMethodChannel(name: "app.wheelhouse/window", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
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
    guard let container, let flutterView else { return }
    guard let args, args["enabled"] as? Bool == true,
          let x = args["x"] as? Double, let y = args["y"] as? Double,
          let w = args["w"] as? Double, let h = args["h"] as? Double
    else {
      glass?.removeFromSuperview()
      glass = nil
      window?.invalidateShadow()
      return
    }
    let radius = CGFloat(args["radius"] as? Double ?? 0)
    let dark = args["dark"] as? Bool ?? false
    let frame = NSRect(x: x, y: container.bounds.height - y - h, width: w, height: h)

    if glass == nil {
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
      container.addSubview(view, positioned: .below, relativeTo: flutterView)
      glass = view
    }
    guard let glass else { return }
    glass.frame = frame
    glass.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    if #available(macOS 26.0, *), let g = glass as? NSGlassEffectView {
      g.cornerRadius = radius
    } else {
      glass.layer?.cornerRadius = radius
      glass.layer?.masksToBounds = true
    }
    window?.invalidateShadow()
  }
}
