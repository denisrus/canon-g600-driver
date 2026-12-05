import AppKit
import os.log

// Sandbox-compatible PDE entry point. No networking or printer commands.
@objc(G680PrintPanels)
final class G680PrintPanels: NSObject, PDEPlugIn {
  init?(bundle: Bundle) {
    super.init()
    os_log("G680 native panels: initializing")
  }

  func pdePanels(forType type: String, withHostInfo host: PDEPlugInCallbackProtocol) -> [PDEPanel]? {
    os_log("G680 native panels: type=%{public}@, PPD available=%d", type, host.ppdFile() != nil ? 1 : 0)

    guard
      type.caseInsensitiveCompare(kGeneralPrintDialogTypeIDStr as String) == .orderedSame
        || type.caseInsensitiveCompare(kPrinterModuleTypeIDStr as String) == .orderedSame
    else {
      return []
    }

    return [QualityPanel(host: host), ColorPanel(host: host), PaperPanel(host: host), PagePanel(host: host)]
  }

}
