import AppKit

final class PaperPanel: G680Panel {

  init(host: PDEPlugInCallbackProtocol) {
    super.init(
      host: host, name: "Advanced Paper Settings", identifier: "org.g680native.print.paper",
      size: NSSize(width: 500, height: 100), keys: ["G680PaperGap", "G680MismatchMode"])
  }

  override func buildControls() {
    label("Print Head Height:", rect(15, 25, 170, 20), right: true)
    popup("G680PaperGap", rect(198, 19, 280, 28), [["Auto", "Printer Default"], ["Wide", "Avoid Paper Abrasion"]])
    checkbox(
      "G680MismatchMode", "Do not detect paper setting mismatch", rect(35, 66, 440, 24),
      action: #selector(mismatchModeChanged(_:)))
  }

  @objc private func mismatchModeChanged(_ sender: NSButton) {
    choose("G680MismatchMode", sender.state == .on ? "None" : "Auto")
    refresh()
  }

  override func refreshControls() {
    (controls["G680MismatchMode"] as! NSButton).state = value("G680MismatchMode", "None") == "None" ? .on : .off
  }

}
