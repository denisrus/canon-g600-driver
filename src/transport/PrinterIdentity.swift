import Foundation

// Canon's G600 family, including the regional model names in its online manual:
// https://ij.manual.canon/ij/webmanual/Manual/All/G600%20series/EN/CNT/Top.html/1000
// Used by Printer Utility queue identification and USB discovery. Never infer a
// regional model from a serial number, firmware region or user-edited queue name.
enum G600Series {
  static let models = ["G600", "G610", "G620", "G640", "G650", "G660", "G670", "G680", "G690", "G695"]
  static let name = "Canon G600 series"

  static func model(in values: [String]) -> String? {
    let pattern = "\\b(" + models.joined(separator: "|") + ")\\b"
    let expression = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    var family: String?
    for value in values {
      for match in expression.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
        guard let range = Range(match.range, in: value) else {
          continue
        }
        let model = String(value[range]).uppercased()
        if model != "G600" {
          return "Canon " + model
        }
        family = name
      }
    }
    return family
  }

  static func isDeviceModel(_ value: String) -> Bool {
    let model = value.lowercased()
    return models.contains { model == $0.lowercased() || model == $0.lowercased() + " series" }
  }
}
