import Cocoa
import FlutterMacOS
import LocalAuthentication

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutter = FlutterViewController()
    flutter.backgroundColor = NSColor(red: 11 / 255, green: 17 / 255, blue: 24 / 255, alpha: 1)
    contentViewController = flutter
    title = "Satas"
    appearance = NSAppearance(named: .darkAqua)  // Satas is dark in every theme
    minSize = NSSize(width: 760, height: 480)
    // as large as on Windows, but never larger than the screen
    let room = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 860)
    let size = NSSize(width: min(1320, room.width - 40), height: min(860, room.height - 20))
    setFrame(NSRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height), display: true)

    RegisterGeneratedPlugins(registry: flutter)
    let channel = FlutterMethodChannel(name: "satas/mac", binaryMessenger: flutter.engine.binaryMessenger)
    channel.setMethodCallHandler { call, answer in
      switch call.method {
      case "quit":
        // asks the app to close, as if its menu was used: it can still ask to save
        let app = NSRunningApplication(processIdentifier: pid_t(call.arguments as? Int ?? -1))
        answer(app?.terminate() ?? false)
      case "icon":
        let a = call.arguments as? [Any] ?? []
        answer(MainFlutterWindow.icon(a.first as? String ?? "", a.last as? Int ?? 64))
      case "owner":
        MainFlutterWindow.owner(call.arguments as? String ?? "show what is locked", answer)
      case "copySecret":
        let board = NSPasteboard.general, text = call.arguments as? String ?? ""
        board.clearContents()
        // programs that keep a list of copied things leave these out (nspasteboard.org)
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        answer(board.writeObjects([item]) ? nil : FlutterError(code: "copy", message: "Could not copy", details: nil))
      default:
        answer(FlutterMethodNotImplemented)
      }
    }
    super.awakeFromNib()
  }

  /// The picture of an app or a file, as PNG.
  static func icon(_ path: String, _ size: Int) -> FlutterStandardTypedData? {
    guard FileManager.default.fileExists(atPath: path), size > 0, size <= 512,
      let map = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: map)
    NSWorkspace.shared.icon(forFile: path).draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    return map.representation(using: .png, properties: [:]).map { FlutterStandardTypedData(bytes: $0) }
  }

  /// Touch ID or the password of this account, in the window of macOS. Satas only hears yes or no.
  static func owner(_ why: String, _ answer: @escaping FlutterResult) {
    let ask = LAContext()
    var no: NSError?
    guard ask.canEvaluatePolicy(.deviceOwnerAuthentication, error: &no) else {
      // an account without a password has nothing to ask for
      answer(no?.code == LAError.passcodeNotSet.rawValue)
      return
    }
    ask.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why) { ok, _ in
      DispatchQueue.main.async { answer(ok) }
    }
  }
}
