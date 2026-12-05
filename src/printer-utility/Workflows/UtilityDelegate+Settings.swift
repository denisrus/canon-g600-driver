import Foundation

/// Discovering printers, reading their settings and applying settings pages.
extension UtilityDelegate {
  static let quietScheduleKeys = ["silentmode.mode", "silentmode.starttime", "silentmode.endtime"]
  /// Settings the printer only accepts as a complete group.
  private static let groupedSettingKeys = [["autopoweroff.mode", "autopoweroff.time"], quietScheduleKeys]

  var hasQuietSchedule: Bool {
    Self.quietScheduleKeys.allSatisfy { key in
      capability[key] != nil && current[key]?.isEmpty == false
    }
  }

  /// Returns only edited, supported printer fields, completing each grouped setting with its
  /// current values. Local queue preferences are applied separately after the verified device write.
  func requestedFields() -> [String: String] {
    var fields: [String: String] = [:]
    for (key, field) in controls
    where field.enabled && capability[key] != nil && current[key] != nil && field.kind != .number {
      if field.value != current[key] {
        fields[key] = field.value
      }
    }
    for keys in Self.groupedSettingKeys where keys.contains(where: { fields[$0] != nil }) {
      let complete = keys.allSatisfy { capability[$0] != nil && current[$0]?.isEmpty == false }
      for key in keys {
        fields[key] = complete ? fields[key] ?? current[key] : nil
      }
    }
    return fields
  }

  // MARK: - Refreshing

  func refresh(_ sender: Any?) {
    if busy {
      return
    }
    if preview {
      guard selectRequestedQueue(in: queues) else {
        return
      }
      loadPreviewSettings()
      return
    }
    let selectedName = selectedQueueName ?? printer?.name
    clearPrinterState()
    setBusy(true)
    status = "Finding printers…"
    let discover = discoverQueues
    runInBackground {
      discover()
    } completion: { result in
      // Discovery reports problems as an empty list rather than an error.
      self.showDiscoveredQueues((try? result.get()) ?? [], selectedName: selectedName)
    }
  }

  private func showDiscoveredQueues(_ available: [PrinterQueue], selectedName: String?) {
    queues = available
    // A disconnected queue may disappear during Bonjour resolution.
    // Do not silently switch the user's selection to another printer.
    selectedQueue = available.firstIndex(where: { $0.name == selectedName }) ?? (selectedName == nil ? 0 : -1)
    guard selectRequestedQueue(in: available) else {
      // Retain the requested queue for an explicit Refresh, without
      // automatically repeating discovery for a missing/offline queue.
      setBusy(false, resumePendingSelection: false)
      return
    }
    selectedQueueName = printer?.name ?? selectedName
    readSelectedPrinterSettings()
  }

  private func readSelectedPrinterSettings() {
    guard let printer else {
      status =
        queues.isEmpty
        ? "No G600 series printer found. Connect it by USB or add it in macOS Printers & Scanners, then refresh."
        : "The selected printer is unavailable. Choose a printer or refresh."
      setBusy(false)
      return
    }
    status = "Reading printer settings…"
    let host = printer.host
    runInBackground {
      try PrinterSnapshot.read(host: host)
    } completion: { result in
      switch result {
      case .success(let snapshot): self.show(snapshot, for: printer)
      case .failure(let error): self.status = error.localizedDescription
      }
      self.setBusy(false)
    }
  }

  private func show(_ snapshot: PrinterSnapshot, for printer: PrinterQueue) {
    current = snapshot.current
    capability = snapshot.capability
    maintenance = snapshot.maintenance
    baselineMismatch = printer.mismatch
    model = snapshot.modelDescription
    registered = snapshot.registeredPaper
    status =
      snapshot.maintenanceUnavailable
      ? "Settings loaded. Maintenance capabilities unavailable; refresh before running maintenance."
      : "Printer settings are up to date. Choose a tool to see its instructions."
  }

  func updateMedia(_ sender: Any?) {
    guard !busy, let printer else {
      return
    }
    if preview {
      status = "Offline preview. No media query was sent."
      return
    }
    setBusy(true)
    status = "Reading media information…"
    let host = printer.host
    runInBackground { () throws -> String in
      _ = try G680DeviceSettings(host: host).read("GetCapability", service: "print")
      return PrinterMediaService.registeredPaper(host)
    } completion: { result in
      switch result {
      case .success(let registered):
        self.registered = registered
        self.status = "Media information is up to date."
      case .failure(let error):
        self.registered = PrinterMediaService.unavailableMessage
        self.status = error.localizedDescription
      }
      self.setBusy(false)
    }
  }

  // MARK: - Applying a settings page

  func applyPage(_ sender: Any?) {
    if busy {
      return
    }
    let fields = requestedFields()
    if fields["silentmode.mode"] == "time" && fields["silentmode.starttime"] == fields["silentmode.endtime"] {
      sheetStatus = "Choose different start and end times."
      return
    }
    // The mismatch toggle shows "do not detect", the inverse of the queue's G680MismatchMode.
    let mismatch = controls["mismatch"].map { $0.value == "ON" ? "None" : "Auto" } ?? baselineMismatch
    let manualAlignment = controls["manual"].map { $0.value == "ON" }
    if preview {
      sheetStatus = "Offline preview. No settings were sent or saved."
      return
    }
    guard let printer else {
      return
    }
    setBusy(true)
    sheetStatus = "Applying and reading back settings…"
    let apply = deviceApply
    let savesMismatch = mismatch != baselineMismatch
    runInBackground { () throws -> Bool in
      try apply(printer.host, fields)
      return !savesMismatch || PrinterQueueStore.saveMismatch(printer.name, mismatch)
    } completion: { result in
      self.finishApplying(
        fields, result: result, printer: printer, mismatch: mismatch, manualAlignment: manualAlignment)
      self.setBusy(false)
    }
  }

  /// Shows the outcome of applying a settings page. `result` reports whether the queue defaults were saved.
  private func finishApplying(
    _ fields: [String: String], result: Result<Bool, Error>, printer: PrinterQueue, mismatch: String,
    manualAlignment: Bool?
  ) {
    switch result {
    case .failure(let error):
      sheetStatus = error.localizedDescription
    case .success(let savedQueueDefaults):
      current.merge(fields) { _, new in new }
      guard savedQueueDefaults else {
        sheetStatus = "Printer settings applied, but this Mac’s paper-mismatch default could not be saved."
        return
      }
      rememberQueuePreferences(for: printer, mismatch: mismatch, manualAlignment: manualAlignment)
      sheetStatus = "Settings applied. Printer values were read back and verified."
    }
  }

  private func rememberQueuePreferences(for printer: PrinterQueue, mismatch: String, manualAlignment: Bool?) {
    baselineMismatch = mismatch
    var updated = printer
    updated.mismatch = mismatch
    queues[selectedQueue] = updated
    if let manualAlignment {
      UserDefaults.standard.set(manualAlignment, forKey: Self.manualAlignmentKey(printer.name))
    }
  }
}
