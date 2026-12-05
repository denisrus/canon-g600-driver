import AppKit

extension G680Panel {
  @objc func popupChanged(_ sender: NSPopUpButton) {
    guard !refreshing, let key = sender.identifier?.rawValue,
      let value = sender.selectedItem?.representedObject as? String
    else {
      return
    }
    applyPopupChoice(key, value)
    refresh()
  }

  @objc func checkChanged(_ sender: NSButton) {
    guard let key = sender.identifier?.rawValue else {
      return
    }
    choose(key, sender.state == .on ? "True" : "False")
    refresh()
  }

}
