/// The tools shown on the utility's main screen. Raw values are the card order and the
/// `--preview-page` numbers.
enum UtilityTool: Int, CaseIterable {
  case nozzleCheck, printHeadAlignment, cleaning, deepCleaning, inkFlush, inkNotifications
  case bottomPlateCleaning, rollerCleaning, powerOff, autoPower, quietSettings, customSettings
}

extension UtilityTool {
  var title: String {
    switch self {
    case .nozzleCheck: "Nozzle Check"
    case .printHeadAlignment: "Print Head Alignment"
    case .cleaning: "Cleaning"
    case .deepCleaning: "Deep Cleaning"
    case .inkFlush: "Ink Flush"
    case .inkNotifications: "Ink Notifications"
    case .bottomPlateCleaning: "Bottom Plate Cleaning"
    case .rollerCleaning: "Roller Cleaning"
    case .powerOff: "Power Off"
    case .autoPower: "Auto Power"
    case .quietSettings: "Quiet Settings"
    case .customSettings: "Custom Settings"
    }
  }

  var subtitle: String {
    switch self {
    case .nozzleCheck: "Inspect a printed test pattern"
    case .printHeadAlignment: "Correct lines and color alignment"
    case .cleaning: "Clear blocked nozzles"
    case .deepCleaning: "For persistent nozzle problems"
    case .inkFlush: "Uses a very large amount of ink"
    case .inkNotifications: "Alerts and refill counters"
    case .bottomPlateCleaning: "Remove marks on paper backs"
    case .rollerCleaning: "Improve paper feeding"
    case .powerOff: "Turn the printer off"
    case .autoPower: "Automatic on and off"
    case .quietSettings: "Always quiet or scheduled"
    case .customSettings: "Drying time and paper handling"
    }
  }

  /// The device action a one-step tool sends, or `nil` for tools that edit settings.
  var deviceAction: String? {
    switch self {
    case .nozzleCheck: "nozzle-check"
    case .cleaning: "clean"
    case .deepCleaning: "deep-clean"
    case .inkFlush: "ink-flush"
    case .bottomPlateCleaning: "bottom-clean"
    case .rollerCleaning: "roller-clean"
    case .powerOff: "power-off"
    case .printHeadAlignment, .inkNotifications, .autoPower, .quietSettings, .customSettings: nil
    }
  }

  /// The maintenance capability the printer must advertise before the tool is offered.
  var requiredCapability: String? {
    switch self {
    case .nozzleCheck: "TestPrint.nozzle_check"
    case .printHeadAlignment: "TestPrint.auto_registration"
    case .cleaning: "Cleaning.regular"
    case .deepCleaning: "Cleaning.deep"
    case .inkFlush: "Cleaning.choke"
    case .bottomPlateCleaning: "RollerCleaning.platen"
    case .rollerCleaning: "RollerCleaning.roller"
    case .inkNotifications, .powerOff, .autoPower, .quietSettings, .customSettings: nil
    }
  }
}

/// One card on the main screen. `id` is the tool's raw value.
struct UtilityCard: Identifiable {
  let id: Int
  let title: String
  let subtitle: String

  static let all: [UtilityCard] = UtilityTool.allCases.map {
    UtilityCard(id: $0.rawValue, title: $0.title, subtitle: $0.subtitle)
  }
}
