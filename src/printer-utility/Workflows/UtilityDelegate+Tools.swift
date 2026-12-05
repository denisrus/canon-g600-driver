import Foundation

/// Building each tool's page.
extension UtilityDelegate {
  func openCard(_ index: Int) {
    guard !busy, sheet == nil, UtilityCard.all.indices.contains(index), cardEnabled(index),
      let tool = UtilityTool(rawValue: index)
    else {
      return
    }
    page = String(index)
    switch tool {
    case .autoPower: openAutoPower()
    case .quietSettings: openQuietSettings()
    case .customSettings: openCustomSettings()
    case .inkNotifications: openInkNotifications()
    case .printHeadAlignment: openAlignment()
    case .nozzleCheck, .cleaning, .deepCleaning, .inkFlush, .bottomPlateCleaning, .rollerCleaning, .powerOff:
      openMaintenanceTool(tool)
    }
  }

  private func openAutoPower() {
    beginPage("Auto Power", height: 440)
    instructions = "Turn on when a print job arrives, or turn off after a period of inactivity."
    choice("autopoweron", title: "Auto power on", labels: ["Disabled", "Enabled"], values: ["OFF", "ON"])
    choice("autopoweroff.mode", title: "Auto power off", labels: ["Disabled", "Enabled"], values: ["OFF", "ON"])
    choice(
      "autopoweroff.time", title: "Idle time",
      labels: ["15 minutes", "30 minutes", "1 hour", "2 hours", "4 hours"],
      values: ["15", "30", "60", "120", "240"])
    addApply(.apply, title: "Apply")
  }

  private func openQuietSettings() {
    beginPage("Quiet Settings", height: 460)
    let editable = preview || hasQuietSchedule
    instructions =
      "Reduce operating noise. Printing may take longer. A schedule can span midnight; equal start and end times are not active."
    choice(
      "silentmode.mode", title: "Quiet mode",
      labels: ["Off", "Always on", "During specified hours"], values: ["OFF", "ON", "time"])
    for (key, title) in [
      ("silentmode.starttime", "Start (24-hour time)"),
      ("silentmode.endtime", "End (24-hour time)"),
    ] {
      addField(UtilityField(key, title, kind: .time, value: current[key] ?? "", enabled: editable))
    }
    addApply(.apply, title: "Apply")
    if !editable {
      controls["silentmode.mode"]?.enabled = false
      applyEnabled = false
      sheetStatus = "The printer did not report its full quiet schedule. Refresh before making changes."
    }
  }

  private func openCustomSettings() {
    beginPage("Custom Settings", height: 470)
    let dryLevel = current["drylevel"] ?? ""
    let dryLevelEditable = (capability["drylevel"] ?? "").components(separatedBy: ",").contains(dryLevel)
    addField(
      UtilityField(
        "drylevel", "Ink drying wait time", kind: .slider, value: current["drylevel"] ?? "1",
        enabled: dryLevelEditable))
    choice(
      "papergap", title: "Prevent paper abrasion",
      labels: ["Off — automatic head height", "On — wider head gap"], values: ["auto", "wide"])
    // The mismatch default is a native queue option; system queues have no such setting.
    if printer?.isNative != false {
      addField(
        UtilityField(
          "mismatch", "Do not detect paper setting mismatches", kind: .toggle,
          value: baselineMismatch == "None" ? "ON" : "OFF"))
    }
    addField(
      UtilityField("manual", "Align heads manually", kind: .toggle, value: prefersManualAlignment ? "ON" : "OFF"))
    addApply(.apply, title: "Apply")
  }

  private func openInkNotifications() {
    beginPage("Remaining Ink Notifications", height: 510)
    instructions =
      "Low-ink alerts use estimated counters. When alerts are off, check every tank visually and refill before the lower line."
    choice("ink_detect", title: "Low-ink notification", labels: ["Enabled", "Disabled"], values: ["ON", "OFF"])
    choice(
      "resetColor", title: "Refilled ink",
      labels: ["All colors", "Black", "Cyan", "Magenta", "Yellow", "Gray", "Red"],
      values: ["all", "BK", "C", "M", "Y", "GY", "R"])
    controls["resetColor"]?.value = "all"
    addApply(.resetInk, title: "I Refilled — Reset Counter")
  }

  private func openAlignment() {
    beginPage("Print Head Alignment", height: 440)
    instructions =
      "Correct color and line misalignment. To start alignment, load two sheets of A4 or Letter plain paper in the rear tray. Keep the cover closed and wait until printing ends (about 3 minutes). To print current alignment values only, load one sheet."
    addApply(.alignment, title: "Start Alignment")
  }

  private func openMaintenanceTool(_ tool: UtilityTool) {
    beginPage(tool.title, height: 440)
    instructions = tool.maintenanceInstructions
    addApply(.run, title: tool.runButtonTitle)
  }
}

extension UtilityTool {
  /// Preparation instructions shown before a one-step maintenance tool runs.
  fileprivate var maintenanceInstructions: String {
    switch self {
    case .nozzleCheck:
      "Load one sheet of A4 or Letter plain paper in the rear tray. Print the pattern and look for missing lines or faint colors. Only clean if the pattern shows a problem."
    case .cleaning:
      "Clears blocked print-head nozzles. Use when a color is missing or faint despite sufficient ink. Check all ink tanks and free maintenance-cartridge capacity first. Uses approximately 0.1 g of ink."
    case .deepCleaning:
      "Use after two ordinary cleanings fail. Check all ink tanks and maintenance-cartridge space. If this still fails, turn the printer off, leave it plugged in for 24 hours, then try Deep Cleaning once more before considering Ink Flush. Uses approximately 1.5 g of ink."
    case .inkFlush:
      "Use only if Deep Cleaning still fails after the advised 24-hour wait and repeat. Low ink can damage the printer. Refill every tank to at least the marked dot and check maintenance-cartridge capacity. Uses approximately 73 g of ink."
    case .bottomPlateCleaning:
      "For ink marks on the back of paper. Fold an A4 or Letter plain sheet across its middle and unfold it. Load it upright in the rear tray with the raised crease facing down."
    case .rollerCleaning:
      "First remove all paper from the rear tray. The rollers turn without paper. After they stop, load three sheets of A4 or Letter plain paper and run the second pass."
    case .powerOff:
      "Turn off the printer remotely. You will need to press the physical ON button to turn it on again."
    case .printHeadAlignment, .inkNotifications, .autoPower, .quietSettings, .customSettings:
      ""
    }
  }

  fileprivate var runButtonTitle: String {
    switch self {
    case .nozzleCheck: "Print Pattern"
    case .inkFlush: "Perform Ink Flush"
    case .powerOff: "Power Off"
    default: "Start"
    }
  }
}
