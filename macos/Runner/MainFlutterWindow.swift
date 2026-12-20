import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  // Login autostart entry passes --autostart (mirrors autostart_service.dart).
  static let isBackgroundLaunch: Bool = CommandLine.arguments.contains { arg in
    arg == "--autostart" || arg == "--hidden" || arg == "--minimized"
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()

    if MainFlutterWindow.isBackgroundLaunch {
      self.setIsVisible(false)
      self.orderOut(nil)
    }
  }
}
