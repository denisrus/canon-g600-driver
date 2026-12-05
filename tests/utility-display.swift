// Offline UI/data checks. Preview cannot contact printers or save settings.
import AppKit
import SwiftUI
import os

@main
@MainActor
private enum UtilityDisplayTests {
  static func main() throws {
    setbuf(stdout, nil)
    if let argument = CommandLine.arguments.firstIndex(of: "--queue-live"),
      argument + 1 < CommandLine.arguments.count
    {
      // Explicit opt-in, read-only check of the same System Settings launch
      // path that failed for a standard dnssd:// Wi-Fi queue.
      let name = CommandLine.arguments[argument + 1]
      _ = NSApplication.shared
      let utility = UtilityDelegate()
      let event = NSAppleEventDescriptor(
        eventClass: UtilityLaunchContext.eventClass, eventID: UtilityLaunchContext.open,
        targetDescriptor: .null(), returnID: -1, transactionID: 0)
      event.setParam(NSAppleEventDescriptor(string: name), forKeyword: UtilityLaunchContext.printer)
      utility.handleUtilityLaunch(event, withReplyEvent: .null())
      utility.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApp))
      let deadline = Date().addingTimeInterval(25)
      while utility.busy && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
      }
      guard !utility.busy, utility.printer?.name == name, utility.pendingQueue == nil,
        !utility.current.isEmpty, !utility.maintenance.isEmpty,
        G600Series.isDeviceModel(utility.capability["model"] ?? "")
      else {
        throw SettingsFailure(message: "Live queue launch failed: " + utility.status)
      }
      try utility.writeSnapshot("build/utility-live-queue.png")
      print(
        "PASS: live System Settings queue selection, Wi-Fi resolution, settings and maintenance capabilities, rear-tray media"
      )
      print("Queue: \(name); model: \(utility.model); \(utility.registered)")
      utility.window.close()
      return
    }
    if CommandLine.arguments.contains("--usb-live") {
      let queues = PrinterQueueStore.queues().filter {
        $0.host.hasPrefix("usb://")
      }
      guard let printer = queues.first, let host = Optional(printer.host) else {
        throw SettingsFailure(message: "No compatible G680 USB queue found.")
      }
      let client = G680DeviceSettings(host: host)
      let cap = G680DeviceSettings.values(try client.read("GetCapability", service: "device"))
      let current = G680DeviceSettings.values(
        try client.read("GetConfiguration", service: "device"))
      let maintenance = G680DeviceSettings.maintenanceActions(
        try client.read("GetCapability", service: "maintenance"))
      precondition(cap["model"] == "G600 series" && !current.isEmpty && !maintenance.isEmpty)
      print(
        "PASS: live USB utility queue \(printer.name), \(cap["model"]!) \(cap["firmver"] ?? ""), settings, \(maintenance.count) maintenance capabilities"
      )
      print("Media: \(PrinterMediaService.registeredPaper(host))")
      return
    }
    // Keep the shared discovery coverage formerly owned by the standalone Setup tests.
    let usbURI = "usb://Canon/G600%20series?serial=USB%26Fixture&interface=1"
    let usbRecords = USBDiscovery.parse(
      """
      direct \(usbURI) "Canon G600 series" "USB Printer" "MFG:Canon;MDL:G600 series;" ""
      direct \(usbURI) "Canon G600 series" "Duplicate" "" ""
      direct usb://Other/Printer "Other Printer" "USB Printer"
      direct usb://Canon/PRO-200S%20series "Canon PRO-200S" "USB Printer"
      direct usb://Canon/G600%20series "unterminated
      """)
    precondition(usbRecords.count == 1 && usbRecords[0]["uri"] == usbURI)
    precondition(usbRecords[0]["model"] == "Canon G600 series")
    for model in G600Series.models {
      let modelURI = "usb://Canon/\(model)%20series?serial=RegionalFixture"
      let records = USBDiscovery.parse(
        "direct \(modelURI) \"Canon G600 series\" \"USB Printer\" \"MFG:Canon;MDL:\(model) series;\" \"\""
      )
      precondition(records.count == 1)
      precondition(records[0]["name"] == (model == "G600" ? "Canon G600 series" : "Canon " + model))
      precondition(G600Series.isDeviceModel(model) && G600Series.isDeviceModel(model + " series"))
    }
    for other in ["G630", "G6000", "G6500 series", "PRO-200S", "Other G680 printer"] {
      precondition(!G600Series.isDeviceModel(other))
    }
    precondition(G600Series.model(in: ["Canon G6000", "Canon G6500"]) == nil)
    precondition(
      G600Series.model(in: ["Canon G600 series", "(Canon PIXMA G640 series)"]) == "Canon G640")
    print(
      "PASS: quoted USB discovery records, deduplication, regional model metadata and foreign/malformed identity rejection"
    )
    precondition(
      PrinterQueueStore.connection(for: "usb://Canon/G600%20series?serial=618510")
        == "usb://Canon/G600%20series?serial=618510")
    for uri in [
      "usb://Other/G600%20series", "usb://Canon/PRO-200S%20series",
      "usb://Canon/G600%20series?serial=%0a", "socket://printer.local",
    ] {
      precondition(PrinterQueueStore.connection(for: uri) == nil)
    }
    print(
      "PASS: automatic G600 USB queue detection, native USB/Wi-Fi reuse and foreign/malformed queue rejection"
    )
    for scheme in ["ipp", "ipps", "socket"] {
      precondition(
        PrinterQueueStore.connection(
          for: "\(scheme)://[2001:db8::1]/ipp/print",
          makeAndModel: "Canon G680") == "2001:db8::1")
    }
    var destination = cups_dest_t()
    for code: Int32 in [0, -1] {
      let saved = PrinterQueueStore.saveMismatch("Auto", destination: &destination) { code }
      precondition(saved == (code == 0))
    }
    precondition(
      String(cString: cupsGetOption("G680MismatchMode", destination.num_options, destination.options)) == "Auto")
    cupsFreeOptions(destination.num_options, destination.options)
    let bonjourURI =
      "dnssd://Canon%20G600%20series._ipps._tcp.local./?uuid=00000000-0000-1000-8000-0018d5618510"
    var resolved: [String] = []
    let wifi = PrinterQueueStore.record(
      name: "Canon_G600_series_2",
      options: [
        "device-uri": bonjourURI, "printer-info": "Canon G600 series WiFi",
        "printer-make-and-model": "Canon G600 series 0.3.25 (Native)",
        "G680MismatchMode": "Auto",
      ],
      resolveBonjour: { uri in
        resolved.append(uri)
        return "printer.local."
      })!
    precondition(resolved == [bonjourURI])
    for uri in [
      "g680usb://Canon/G600%20series?serial=618510", "g680native://printer.local.:9100/",
      "g600ipp://printer.local.:631/ipp/print", "g600ipps://printer.local.:631/ipp/print",
      bonjourURI.replacingOccurrences(of: "dnssd://", with: "g600dnssd://"),
    ] {
      precondition(
        PrinterQueueStore.connection(
          for: uri, makeAndModel: "Canon G600 series",
          resolveBonjour: { _ in preconditionFailure("Resolved an obsolete queue address") }) == nil)
    }
    precondition(wifi.name == "Canon_G600_series_2" && wifi.host == "printer.local.")
    precondition(
      wifi.title == "Canon G600 series WiFi" && wifi.isNative && wifi.mismatch == "Auto")
    precondition(
      PrinterQueueStore.connection(
        for: bonjourURI, makeAndModel: "Canon G600 series", resolveBonjour: { _ in nil }) == nil)
    for model in ["", "Canon SELPHY CP1500", "Canon G6000", "OtherVendor G600"] {
      precondition(
        PrinterQueueStore.connection(
          for: bonjourURI, makeAndModel: model,
          resolveBonjour: { _ in
            preconditionFailure("Resolved an unrelated printer")
          }) == nil)
    }
    for scheme in ["ipp", "ipps", "socket"] {
      precondition(
        PrinterQueueStore.connection(
          for: scheme + "://printer.local.:631/ipp/print", makeAndModel: "Canon G640")
          == "printer.local.")
      for host in ["localhost", "127.0.0.1", "[::1]"] {
        precondition(
          PrinterQueueStore.connection(
            for: scheme + "://" + host + ":631/ipp/print", makeAndModel: "Canon G600 series") == nil
        )
      }
    }
    precondition(
      PrinterQueueStore.connection(
        for: "ippusb://Canon%20G600%20series._ipp._tcp.local./", makeAndModel: "Canon G600 series")
        == nil)
    print(
      "PASS: system-added Wi-Fi queue identity/model/defaults, exact Bonjour URI resolution, IPP/IPPS/socket hosts, offline discovery and foreign/local-USB-proxy exclusion"
    )
    _ = NSApplication.shared
    let utility = UtilityDelegate()
    utility.preview = true
    utility.applicationDidFinishLaunching(
      Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApp))
    func launchEvent(_ id: AEEventID, queue: String?) -> NSAppleEventDescriptor {
      let event = NSAppleEventDescriptor(
        eventClass: UtilityLaunchContext.eventClass, eventID: id,
        targetDescriptor: .null(), returnID: -1, transactionID: 0)
      if let queue {
        event.setParam(
          NSAppleEventDescriptor(string: queue), forKeyword: UtilityLaunchContext.printer)
      }
      return event
    }

    let openUSB = launchEvent(UtilityLaunchContext.open, queue: "USB_Queue")
    precondition(UtilityLaunchContext.queue(in: openUSB) == "USB_Queue")
    precondition(
      UtilityLaunchContext.queue(in: launchEvent(UtilityLaunchContext.reopen, queue: "WiFi_Queue"))
        == "WiFi_Queue")
    for name in [nil, "", "bad\nqueue", String(repeating: "a", count: 128)] as [String?] {
      precondition(
        UtilityLaunchContext.queue(in: launchEvent(UtilityLaunchContext.open, queue: name)) == nil)
    }
    precondition(
      UtilityLaunchContext.queue(in: launchEvent(0x6f64_6f63, queue: "USB_Queue")) == nil)
    let malformed = launchEvent(UtilityLaunchContext.open, queue: nil)
    malformed.setParam(NSAppleEventDescriptor(int32: 7), forKeyword: UtilityLaunchContext.printer)
    precondition(UtilityLaunchContext.queue(in: malformed) == nil)
    let fakeQueues = [
      PrinterQueue(name: "WiFi_Queue", title: "Same printer", host: ""),
      PrinterQueue(name: "USB_Queue", title: "Same printer", host: ""),
    ]
    let coldLaunch = UtilityDelegate()
    coldLaunch.preview = true
    coldLaunch.handleUtilityLaunch(openUSB, withReplyEvent: .null())
    precondition(coldLaunch.window == nil && coldLaunch.pendingQueue == "USB_Queue")
    precondition(coldLaunch.selectRequestedQueue(in: fakeQueues) && coldLaunch.selectedQueue == 1)
    utility.applicationWillFinishLaunching(
      Notification(name: NSApplication.willFinishLaunchingNotification, object: NSApp))
    let originalQueues = utility.queues
    utility.queues = [wifi]
    let openWiFi = launchEvent(UtilityLaunchContext.open, queue: "Canon_G600_series_2")
    let wifiReply = NSAppleEventDescriptor.null()
    utility.handleUtilityLaunch(openWiFi, withReplyEvent: wifiReply)
    precondition(utility.printer?.name == "Canon_G600_series_2" && utility.pendingQueue == nil)
    utility.queues = fakeQueues
    func dispatchLaunch(_ event: NSAppleEventDescriptor) {
      let reply = NSAppleEventDescriptor.null()
      let result = NSAppleEventManager.shared().dispatchRawAppleEvent(
        event.aeDesc!, withRawReply: UnsafeMutablePointer(mutating: reply.aeDesc!),
        handlerRefCon: Unmanaged.passUnretained(utility).toOpaque())
      precondition(result == 0)
    }

    dispatchLaunch(openUSB)
    precondition(utility.selectedQueue == 1 && utility.pendingQueue == nil)
    dispatchLaunch(launchEvent(UtilityLaunchContext.reopen, queue: nil))
    precondition(utility.selectedQueue == 1)
    utility.setBusy(true)
    dispatchLaunch(launchEvent(UtilityLaunchContext.reopen, queue: "WiFi_Queue"))
    precondition(utility.selectedQueue == 1 && utility.pendingQueue == "WiFi_Queue")
    utility.setBusy(false)
    RunLoop.current.run(until: Date().addingTimeInterval(0.04))
    precondition(utility.selectedQueue == 0 && utility.pendingQueue == nil)
    utility.openCard(10)
    dispatchLaunch(openUSB)
    precondition(utility.selectedQueue == 0 && utility.sheet != nil)
    utility.closePage(nil)
    precondition(utility.selectedQueue == 1 && utility.pendingQueue == nil)
    dispatchLaunch(launchEvent(UtilityLaunchContext.reopen, queue: "Removed_Queue"))
    precondition(
      utility.printer == nil && utility.current.isEmpty && utility.pendingQueue == "Removed_Queue")
    utility.selectQueue(0)
    precondition(utility.selectedQueue == 0 && utility.pendingQueue == nil)
    utility.queues = originalQueues
    utility.selectedQueue = 0
    utility.loadPreviewSettings()
    print(
      "PASS: printer-panel open/reopen Apple events, cold launch, exact USB/Wi-Fi queue matching, busy/sheet deferral, missing queue and standalone selection"
    )
    func settle() {
      RunLoop.current.run(until: Date().addingTimeInterval(0.04))
    }

    func completeRequest() {
      let deadline = Date().addingTimeInterval(5)
      while utility.busy && Date() < deadline {
        settle()
      }
      precondition(!utility.busy, "Mock request timed out")
      settle()
    }

    func snapshot(_ name: String) throws {
      settle()
      try utility.writeSnapshot("build/swiftui-utility-" + name + ".png")
    }

    try snapshot("main")
    utility.openCard(10)
    let start = utility.controls["silentmode.starttime"]!.value
    let end = utility.controls["silentmode.endtime"]!.value
    for mode in ["ON", "OFF", "time", "ON", "time"] {
      utility.controls["silentmode.mode"]!.value = mode
      precondition(utility.quietTimesVisible == (mode == "time"))
      precondition(utility.controls["silentmode.starttime"]!.value == start)
      precondition(utility.controls["silentmode.endtime"]!.value == end)
      settle()
    }
    precondition(
      utility.requestedFields() == [
        "silentmode.mode": "time",
        "silentmode.starttime": start, "silentmode.endtime": end,
      ])
    utility.controls["silentmode.endtime"]!.value = start
    utility.applyPage(nil)
    precondition(utility.sheetStatus == "Choose different start and end times.")
    utility.controls["silentmode.endtime"]!.value = end
    utility.setBusy(true)
    utility.closePage(nil)
    utility.openCard(9)
    precondition(utility.sheet != nil && utility.page == "10")
    precondition(!utility.windowShouldClose(utility.window))
    precondition(utility.applicationShouldTerminate(NSApp) == .terminateCancel)
    utility.setBusy(false)
    precondition(utility.controls["silentmode.mode"]!.enabled)
    try snapshot("quiet-scheduled")
    utility.closePage(nil)
    for card in UtilityCard.all {
      utility.openCard(card.id)
      precondition(utility.sheet != nil && utility.page == String(card.id))
      try snapshot("page-\(card.id)")
      utility.closePage(nil)
    }
    for stage in [1, 3] {
      utility.page = "1"
      utility.showManualValues(stage)
      precondition(utility.controls.count == (stage == 1 ? 16 : 11))
      precondition(utility.controls.values.allSatisfy { $0.kind == .number && $0.value.isEmpty })
      try snapshot("manual-\(stage)")
      utility.closePage(nil)
    }
    // The tool sheet's action runs directly; preview still blocks all I/O.
    utility.deviceAction = { _, _ in preconditionFailure("Preview performed an action") }
    utility.deviceApply = { _, _ in preconditionFailure("Preview applied settings") }
    for card in UtilityCard.all {
      utility.openCard(card.id)
      utility.performPrimaryAction()
      precondition(utility.sheetStatus.contains("Offline preview"))
      utility.closePage(nil)
    }
    utility.openCard(1)
    utility.printAlignmentValues(nil)
    precondition(utility.sheetStatus.contains("Offline preview"))
    utility.closePage(nil)
    utility.openCard(5)
    utility.controls["ink_detect"]!.value = "OFF"
    utility.applyPage(nil)
    precondition(utility.sheetStatus.contains("Offline preview"))
    utility.closePage(nil)
    utility.openCard(11)
    let preferenceKey = "manualAlignment.Preview"
    let originalPreference = UserDefaults.standard.object(forKey: preferenceKey) as? Bool
    utility.controls["manual"]!.value = originalPreference == true ? "OFF" : "ON"
    utility.controls["mismatch"]!.value = "OFF"
    utility.controls["drylevel"]!.value = "5"
    utility.applyPage(nil)
    precondition(UserDefaults.standard.object(forKey: preferenceKey) as? Bool == originalPreference)
    precondition(utility.baselineMismatch == "None" && utility.current["drylevel"] == "3")
    utility.closePage(nil)
    print(
      "PASS: SwiftUI screens; quiet schedule preservation; busy/quit guards; direct actions; preview isolation"
    )

    // Exercise asynchronous UI completions with injected in-memory device operations.
    // No printer or local queue changes are possible through these closures.
    utility.preview = false
    utility.maintenance = [
      "TestPrint.auto_registration": "yes", "Cleaning.choke": "yes",
      "RollerCleaning.roller": "yes", "TestPrint.nozzle_check": "yes",
    ]
    precondition(utility.cardSupported(1) && !utility.cardSupported(2))
    let recordedActions = OSAllocatedUnfairLock(initialState: [String]())
    let recordedWrites = OSAllocatedUnfairLock(initialState: [[String: String]]())
    var actions: [String] { recordedActions.withLock { $0 } }
    var writes: [[String: String]] { recordedWrites.withLock { $0 } }
    utility.deviceAction = { _, action in recordedActions.withLock { $0.append(action) } }
    utility.deviceApply = { _, fields in recordedWrites.withLock { $0.append(fields) } }
    let startTime = utility.current.removeValue(forKey: "silentmode.starttime")
    utility.openCard(10)
    precondition(utility.controls["silentmode.starttime"]?.value == "")
    precondition(utility.controls["silentmode.mode"]?.enabled == false && !utility.applyEnabled)
    utility.controls["silentmode.mode"]?.value = "ON"
    precondition(utility.requestedFields().isEmpty)
    utility.performPrimaryAction()
    precondition(writes.isEmpty && !utility.busy)
    utility.closePage(nil)
    utility.current["silentmode.starttime"] = startTime
    utility.openCard(9)
    utility.controls["autopoweroff.mode"]!.value = "ON"
    precondition(
      utility.requestedFields() == ["autopoweroff.mode": "ON", "autopoweroff.time": "240"])
    utility.performPrimaryAction()
    completeRequest()
    precondition(writes.last == ["autopoweroff.mode": "ON", "autopoweroff.time": "240"])
    precondition(utility.current["autopoweroff.mode"] == "ON")
    utility.closePage(nil)
    // Disabled fields remain disabled after a request; they cannot become accidental edits.
    utility.current.removeValue(forKey: "autopoweron")
    utility.openCard(9)
    precondition(utility.controls["autopoweron"]!.enabled == false)
    utility.setBusy(true)
    utility.setBusy(false)
    precondition(utility.controls["autopoweron"]!.enabled == false)
    utility.closePage(nil)
    utility.openCard(7)
    utility.performPrimaryAction()
    completeRequest()
    precondition(utility.manualStage == 1 && utility.applyTitle == "Run Paper Pass")
    precondition(utility.instructions.contains("three sheets"))
    utility.performPrimaryAction()
    completeRequest()
    precondition(utility.manualStage == 0 && utility.applyTitle == "Start Again")
    precondition(utility.instructions.contains("remove all paper"))
    precondition(Array(actions.suffix(2)) == ["roller-clean", "roller-clean"])
    utility.closePage(nil)
    utility.page = "1"
    utility.showManualValues(1)
    for field in utility.controls.values {
      field.value = "0"
    }
    utility.performPrimaryAction()
    completeRequest()
    precondition(utility.manualStage == 3 && utility.applyTitle == "Enter Pattern 2 Values…")
    precondition(utility.controls.values.allSatisfy { !$0.enabled })
    precondition(writes.last!.count == 16 && actions.last == "manual-align-2")
    utility.performPrimaryAction()
    precondition(utility.manualStage == 4 && utility.controls.count == 11)
    for field in utility.controls.values {
      field.value = "0"
    }
    utility.performPrimaryAction()
    completeRequest()
    precondition(utility.manualStage == 0 && !utility.applyEnabled && utility.applyTitle == "Saved")
    precondition(writes.last!.count == 11)
    utility.closePage(nil)
    utility.maintenance.merge([
      "Cleaning.regular": "yes", "Cleaning.deep": "yes", "RollerCleaning.platen": "yes",
    ]) { _, new in new }
    for (index, action) in [
      (0, "nozzle-check"), (2, "clean"), (3, "deep-clean"), (4, "ink-flush"),
      (6, "bottom-clean"), (8, "power-off"),
    ] {
      let count = actions.count
      utility.openCard(index)
      settle()
      precondition(actions.count == count, "Opening a tool sent a request")
      utility.closePage(nil)
      precondition(actions.count == count, "Closing a tool sent a request")
      utility.openCard(index)
      precondition(!utility.applyTitle.contains("…"))
      utility.performPrimaryAction()
      precondition(utility.busy)
      utility.performPrimaryAction()
      completeRequest()
      precondition(actions.count == count + 1 && actions.last == action)
      utility.closePage(nil)
    }
    // Power Off clears settings; restore offline fixtures for the remaining tools.
    utility.loadPreviewSettings()
    utility.openCard(1)
    utility.performPrimaryAction()
    completeRequest()
    precondition(actions.last == (originalPreference == true ? "manual-align-1" : "auto-align"))
    precondition(utility.sheetStatus.contains("wait until printing has completely stopped"))
    utility.printAlignmentValues(nil)
    completeRequest()
    precondition(actions.last == "alignment-values")
    utility.closePage(nil)
    utility.openCard(5)
    utility.controls["resetColor"]!.value = "BK"
    utility.performPrimaryAction()
    completeRequest()
    precondition(actions.last == "reset-ink:BK" && utility.sheetStatus == "Counter reset accepted.")
    for value in ["OFF", "ON"] {
      utility.controls["ink_detect"]!.value = value
      utility.applyPage(nil)
      completeRequest()
      precondition(writes.last == ["ink_detect": value] && utility.current["ink_detect"] == value)
    }
    utility.closePage(nil)
    utility.openCard(0)
    let previousCount = actions.count
    utility.deviceAction = { _, _ in
      throw NSError(
        domain: "test", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Simulated request failure"])
    }
    utility.performPrimaryAction()
    completeRequest()
    precondition(
      utility.sheetStatus == "Simulated request failure" && actions.count == previousCount)
    utility.closePage(nil)
    utility.window.close()
    print(
      "PASS: single-click requests; grouped settings/read-back UI; disabled fields; two-pass rollers; both alignment groups; close without execution; request failure"
    )

    // Simulate slow/offline discovery without CUPS, Bonjour, USB or a printer.
    // Discovery waits for a main-queue heartbeat, proving the UI can run while
    // it is blocked. An empty host fails settings resolution before any socket I/O.
    let offline = UtilityDelegate()
    let discoveries = OSAllocatedUnfairLock(initialState: 0)
    var discoveryCount: Int { discoveries.withLock { $0 } }
    var heartbeats = 0
    func slowDiscovery(_ result: [PrinterQueue]) {
      offline.discoverQueues = {
        precondition(!Thread.isMainThread, "Discovery blocked the UI thread")
        discoveries.withLock { $0 += 1 }
        let heartbeat = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
          heartbeats += 1
          heartbeat.signal()
        }
        precondition(
          heartbeat.wait(timeout: .now() + 2) == .success,
          "UI did not respond while discovery was waiting")
        return result
      }
    }

    func finishDiscovery() {
      let deadline = Date().addingTimeInterval(5)
      while offline.busy && Date() < deadline {
        settle()
      }
      precondition(!offline.busy, "Offline discovery did not finish")
      settle()
    }

    slowDiscovery([])
    offline.applicationDidFinishLaunching(
      Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApp))
    precondition(offline.busy && offline.status == "Finding printers…")
    finishDiscovery()
    precondition(discoveryCount == 1 && heartbeats == 1 && offline.printer == nil)
    precondition(offline.status.hasPrefix("No G600 series printer found"))

    offline.queues = fakeQueues
    offline.loadPreviewSettings()
    slowDiscovery(fakeQueues)
    offline.selectQueue(1)
    precondition(offline.busy && offline.selectedQueue == 1)
    precondition(offline.current.isEmpty && offline.capability.isEmpty && offline.model.isEmpty)
    finishDiscovery()
    precondition(discoveryCount == 2 && heartbeats == 2)
    precondition(offline.printer?.name == "USB_Queue")
    precondition(offline.status == "The printer address could not be resolved.")
    precondition(offline.maintenance.isEmpty && !offline.cardEnabled(0))

    slowDiscovery([fakeQueues[0]])
    offline.refresh(nil)
    finishDiscovery()
    precondition(discoveryCount == 3 && heartbeats == 3)
    precondition(offline.printer == nil && offline.selectedQueue == -1)
    precondition(offline.status.contains("unavailable"))

    offline.refresh(nil)
    finishDiscovery()
    precondition(discoveryCount == 4 && heartbeats == 4)
    precondition(offline.printer == nil && offline.selectedQueue == -1)
    slowDiscovery(fakeQueues)
    offline.refresh(nil)
    finishDiscovery()
    precondition(discoveryCount == 5 && heartbeats == 5)
    precondition(offline.printer?.name == "USB_Queue")

    offline.pendingQueue = "Removed_Queue"
    offline.refresh(nil)
    finishDiscovery()
    precondition(discoveryCount == 6 && heartbeats == 6)
    precondition(offline.printer == nil && offline.pendingQueue == "Removed_Queue")
    precondition(offline.status.contains("unavailable"))
    offline.window.close()
    print(
      "PASS: responsive startup and disconnected selection, stale-state clearing, missing launch queue without automatic discovery retries; no hardware I/O"
    )
  }

}
