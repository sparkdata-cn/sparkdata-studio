import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // 首次使用打开完整行情工作区，随后尊重用户保存的窗口位置与大小。
    let frameName = "SparkDataWorkbench"
    if !self.setFrameUsingName(frameName) {
      let available = self.screen?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
      self.setContentSize(NSSize(width: min(1280, available.width - 32),
                                 height: min(720, available.height - 64)))
      self.center()
    }
    self.setFrameAutosaveName(frameName)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
