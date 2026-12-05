import AppKit

/// Reads the queue that System Settings names when it opens the utility from a printer's panel.
enum UtilityLaunchContext {
  static let eventClass = AEEventClass(kCoreEventClass)
  static let open = AEEventID(kAEOpenApplication)
  static let reopen = AEEventID(kAEReopenApplication)
  /// System Settings stores the CUPS queue name under the 'prdt' keyword, which the SDK names `keyAEPropData`.
  static let printer = AEKeyword(keyAEPropData)

  /// Text descriptor types accepted for the queue name.
  private static let textTypes: [DescType] = [DescType(typeChar), DescType(typeUnicodeText), DescType(typeUTF8Text),]

  /// Returns the queue name carried by an open or reopen event, if it is a plausible CUPS name.
  static func queue(in event: NSAppleEventDescriptor) -> String? {
    guard event.eventClass == eventClass, [open, reopen].contains(event.eventID),
      let parameter = event.paramDescriptor(forKeyword: printer),
      textTypes.contains(parameter.descriptorType),
      let name = parameter.stringValue,
      !name.isEmpty, name.utf8.count <= 127,
      !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    else {
      return nil
    }
    return name
  }
}

extension UtilityDelegate {
  func applicationWillFinishLaunching(_ notification: Notification) {
    // System Settings passes the queue in an open/reopen Apple event, rather
    // than in argv. Register before AppKit delivers the initial launch event.
    for event in [UtilityLaunchContext.open, UtilityLaunchContext.reopen] {
      NSAppleEventManager.shared().setEventHandler(
        self, andSelector: #selector(handleUtilityLaunch(_:withReplyEvent:)),
        forEventClass: UtilityLaunchContext.eventClass, andEventID: event)
    }
  }

  @objc func handleUtilityLaunch(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
    if let queue = UtilityLaunchContext.queue(in: event) {
      pendingQueue = queue
      applyPendingLaunchSelection()
    }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func applyPendingLaunchSelection() {
    // Never redirect an active operation or discard an open settings sheet.
    // setBusy(false) and closePage resume the pending selection when safe.
    guard window != nil, !busy, sheet == nil, pendingQueue != nil else {
      return
    }
    refresh(nil)
  }

  /// Selects the queue requested at launch. Returns `false`, after explaining why, when it is not available.
  func selectRequestedQueue(in available: [PrinterQueue]) -> Bool {
    guard let name = pendingQueue else {
      return true
    }
      
    guard let index = available.firstIndex(where: { $0.name == name }) else {
      selectedQueue = -1
      clearPrinterState()
      status = "The printer selected in System Settings is unavailable. Choose a printer or refresh."
      return false
    }
      
    selectedQueue = index
    selectedQueueName = name
    pendingQueue = nil
    return true
  }
}
