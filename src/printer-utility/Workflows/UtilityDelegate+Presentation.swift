import AppKit
import SwiftUI

extension UtilityDelegate {
  func beginPage(_ title: String, height: CGFloat) {
    controls = [:]
    fieldOrder = []
    instructions = ""
    sheetStatus = ""
    sheetTitle = title
    applyEnabled = true
    let sheet = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 620, height: max(440, height)),
      styleMask: .titled, backing: .buffered, defer: false)
    self.sheet = sheet
    sheet.title = title
    sheet.isReleasedWhenClosed = false
    sheet.contentView = NSHostingView(rootView: UtilityPageView(utility: self))
    window.beginSheet(sheet)
  }

  func closePage(_ sender: Any?) {
    guard !busy else {
      return
    }
    if let sheet {
      window.endSheet(sheet)
    }
    sheet = nil
    controls = [:]
    fieldOrder = []
    manualStage = 0
    applyPendingLaunchSelection()
  }

  func addField(_ field: UtilityField) {
    controls[field.id] = field
    fieldOrder.append(field.id)
  }

  func choice(_ key: String, title: String, labels: [String], values: [String]) {
    let value = current[key] ?? ""
    let enabled =
      key == "resetColor"
      || (current[key] != nil
        && (capability[key] ?? "").components(separatedBy: ",").contains(value))
    addField(
      UtilityField(key, title, value: value, options: Array(zip(labels, values)), enabled: enabled))
    if !enabled {
      sheetStatus = "Some settings were not reported by this printer and cannot be edited."
    }
  }

  func addApply(_ action: PrimaryAction, title: String) {
    primaryAction = action
    applyTitle = title
  }

  func performPrimaryAction() {
    guard !busy, applyEnabled else {
      return
    }
    switch primaryAction {
    case .apply: applyPage(nil)
    case .run: runPage(nil)
    case .resetInk: resetInk(nil)
    case .alignment: startAlignment(nil)
    case .manualAlignment: manualAlignmentNext(nil)
    }
  }

}
