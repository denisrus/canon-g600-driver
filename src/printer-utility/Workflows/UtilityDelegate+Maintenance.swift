import Foundation

/// Sending maintenance actions and following up on the printer's acceptance.
extension UtilityDelegate {
  /// Sends a device action. `completion` learns whether the printer accepted it.
  func execute(_ action: String, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
    if busy {
      return
    }
    if preview {
      sheetStatus = "Offline preview. No action was sent to a printer."
      return
    }
    guard let printer else {
      return
    }
    setBusy(true)
    sheetStatus = "Sending request…"
    let perform = deviceAction
    runInBackground {
      try perform(printer.host, action)
    } completion: { result in
      self.setBusy(false)
      switch result {
      case .success:
        self.sheetStatus = "Request accepted. Wait for the printer to finish before continuing."
        completion?(true)
      case .failure(let error):
        self.sheetStatus = error.localizedDescription
        completion?(false)
      }
    }
  }

  /// Runs the open one-step maintenance tool.
  func runPage(_ sendsenderer: Any?) {
    guard !busy, let tool = currentTool, let action = tool.deviceAction else {
      return
    }
    execute(action) { accepted in
      if accepted {
        self.showAcceptedRequest(for: tool)
      }
    }
  }

  private func showAcceptedRequest(for tool: UtilityTool) {
    switch tool {
    case .rollerCleaning:
      advanceRollerCleaning()
    case .cleaning, .deepCleaning, .inkFlush:
      sheetStatus =
        "Request accepted. After the printer finishes, use Nozzle Check to inspect the result before any further cleaning."
    case .nozzleCheck:
      sheetStatus =
        "Pattern requested. After printing, check for gaps or faint colors. A complete pattern needs no cleaning."
    case .powerOff:
      current = [:]
      sheetStatus = "Power-off request accepted. Press the printer’s ON button to turn it on again."
      setBusy(false)
    case .printHeadAlignment, .inkNotifications, .bottomPlateCleaning, .autoPower, .quietSettings, .customSettings:
      break
    }
  }

  /// Roller cleaning runs twice: first without paper, then a paper pass with three sheets.
  private func advanceRollerCleaning() {
    manualStage += 1
    let firstPassDone = manualStage == 1
    applyTitle = firstPassDone ? "Run Paper Pass" : "Start Again"
    instructions =
      firstPassDone
      ? "Wait until the rollers have stopped. Load three sheets of A4 or Letter plain paper in the rear tray, then run the paper pass."
      : "Wait until all three sheets are ejected. To start again, remove all paper from the rear tray before the first pass."
    sheetStatus =
      firstPassDone
      ? "First pass accepted. After the rollers stop, load three sheets and run the paper pass."
      : "Paper pass accepted. Wait until all three sheets are ejected."
    if manualStage == 2 {
      manualStage = 0
    }
  }

  func resetInk(_ sender: Any?) {
    guard !busy, let color = controls["resetColor"]?.value else {
      return
    }
    execute("reset-ink:" + color) { accepted in
      if accepted {
        self.sheetStatus = "Counter reset accepted."
      }
    }
  }
}
