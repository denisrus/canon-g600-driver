import Combine
import Foundation

// Form state belongs to the utility, so switching quiet mode never discards its times.
final class UtilityField: ObservableObject, Identifiable {
  enum Kind {
      case choice, time, slider, toggle, number
  }
  let id: String
  let title: String
  let kind: Kind
  let options: [(label: String, value: String)]
  @Published var value: String
  @Published var enabled: Bool

  init(_ id: String, _ title: String, kind: Kind = .choice, value: String, options: [(String, String)] = [],
    enabled: Bool = true) {
    self.id = id
    self.title = title
    self.kind = kind
    self.value = value
    self.options = options
    self.enabled = enabled
  }

  static func timeFormatter() -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_GB")
    formatter.dateFormat = "HHmm"
    return formatter
  }

}
