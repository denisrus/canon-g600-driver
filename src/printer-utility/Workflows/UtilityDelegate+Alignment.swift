import Foundation

/// Automatic and manual print head alignment.
///
/// Manual alignment stages: 1 after pattern 1 is requested, 2 while entering pattern 1 values,
/// 3 after pattern 2 is requested, 4 while entering pattern 2 values, and 0 when finished.
extension UtilityDelegate {
  func printAlignmentValues(_ sender: Any?) {
    if busy {
      return
    }
    execute("alignment-values")
  }

  func startAlignment(_ sender: Any?) {
    if busy {
      return
    }
    if manualStage != 0 {
      manualAlignmentNext(sender)
      return
    }
    let manual = prefersManualAlignment
    execute(manual ? "manual-align-1" : "auto-align") { accepted in
      guard accepted else {
        return
      }
      self.sheetStatus =
        "Alignment requested. Keep the cover closed and wait until printing has completely stopped before continuing."
      if manual {
        self.manualStage = 1
        self.applyTitle = "Enter Pattern Values…"
      }
    }
  }

  /// Opens the value entry page for the pattern printed at `stage` 1 or 3.
  func showManualValues(_ stage: Int) {
    if let sheet {
      window.endSheet(sheet)
    }
    sheet = nil
    let pattern = stage == 1 ? 1 : 2
    beginPage("Manual Alignment · Pattern \(pattern)", height: 580)
    instructions =
      "Wait until printing has completely stopped. For each letter on the printed sheet, enter the number with the fewest streaks or stripes. Every value must match this printer’s advertised range."
    let keys = capability.keys.filter { $0.hasPrefix("setregistration.\(pattern).") }.sorted()
    for key in keys {
      let range = capability[key]!.components(separatedBy: ":")
      let sign = key.components(separatedBy: ".").last!
      addField(UtilityField(key, "\(sign) (\(range.first!)…\(range.last!))", kind: .number, value: ""))
    }
    addApply(.manualAlignment, title: stage == 1 ? "Save & Print Pattern 2" : "Save Alignment")
    manualStage = stage + 1
  }

  func manualAlignmentNext(_ sender: Any?) {
    guard !busy else {
      return
    }
    let stage = manualStage
    if stage == 1 || stage == 3 {
      showManualValues(stage)
    } else {
      saveManualAlignment(stage: stage)
    }
  }

  /// Saves the entered values. After pattern 1 the printer is asked for pattern 2.
  private func saveManualAlignment(stage: Int) {
    let fields = controls.mapValues(\.value)
    if fields.isEmpty {
      sheetStatus = "No alignment ranges were reported. Refresh the printer."
      return
    }
    if preview {
      sheetStatus = "Offline preview. No alignment was changed."
      return
    }
    guard let printer else {
      return
    }
    setBusy(true)
    sheetStatus = "Saving alignment values…"
    let apply = deviceApply
    let perform = deviceAction
    let printsSecondPattern = stage == 2
    runInBackground { () throws -> Void in
      try apply(printer.host, fields)
      if printsSecondPattern {
        try perform(printer.host, "manual-align-2")
      }
    } completion: { result in
      self.setBusy(false)
      switch result {
      case .failure(let error): self.sheetStatus = error.localizedDescription
      case .success: self.finishSavingAlignment(printedSecondPattern: printsSecondPattern)
      }
    }
  }

  private func finishSavingAlignment(printedSecondPattern: Bool) {
    sheetStatus =
      printedSecondPattern
      ? "Pattern 2 requested. Wait until printing finishes before entering its values."
      : "Alignment values saved and read back."
    manualStage = printedSecondPattern ? 3 : 0
    for control in controls.values {
      control.enabled = false
    }
    applyEnabled = printedSecondPattern
    applyTitle = printedSecondPattern ? "Enter Pattern 2 Values…" : "Saved"
  }
}
