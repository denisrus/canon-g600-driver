import AppKit

@objc(G680Panel)
class G680Panel: NSObject, PDEPanel {
  let host: PDEPlugInCallbackProtocol
  let keys: [String]
  let summaryKeys: [String]
  private let name: String
  private let identifier: String
  private let size: NSSize
  var values: [String: String] = [:]
  @objc var controls: [String: NSControl] = [:]
  @objc var numberFields: [String: NSTextField] = [:]
  private(set) var view: NSView?
  private(set) var refreshing = false

  init(host: PDEPlugInCallbackProtocol, name: String, identifier: String, size: NSSize, keys: [String],
       excludingFromSummary: Set<String> = []) {
    self.host = host
    self.name = name
    self.identifier = identifier
    self.size = size
    self.keys = keys
    summaryKeys = keys.filter { !excludingFromSummary.contains($0) }
    super.init()
    loadSettings()
  }

  func supportedPPDOptionKeys() -> [String]? { keys }

  func panelName() -> String { name }

  func panelKind() -> String { identifier }

  func panelView() -> NSView? {
    if view == nil {
      view = G680FlippedView(frame: NSRect(origin: .zero, size: size))
      buildControls()
      refresh()
    }
    return view
  }

  func willShow() {
    _ = panelView()
    refresh()
  }

  func shouldHide() -> Bool { true }

  func restoreValues() throws {
    loadSettings()
    refresh()
  }

  func refresh() {
    guard view != nil else {
      return
    }
    refreshing = true
    defer { refreshing = false }
    for key in keys {
      select(key, value(key, ""))
    }
    refreshControls()
  }

  func buildControls() {}

  func refreshControls() {}

  func applyPopupChoice(_ key: String, _ choice: String) {
    choose(key, choice)
  }

}
