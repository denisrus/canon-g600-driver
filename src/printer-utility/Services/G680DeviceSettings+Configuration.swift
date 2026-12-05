import Foundation

/// Validating and writing device settings.
extension G680DeviceSettings {
  /// Settings whose capability value lists the allowed choices, separated by commas.
  private static let enumeratedSettings: Set<String> = [
    "drylevel", "papergap", "autopoweron", "autopoweroff.mode", "autopoweroff.time",
    "silentmode.mode", "ink_detect",
  ]
  private static let quietTimeSettings = ["silentmode.starttime", "silentmode.endtime"]
  /// Settings that only make sense when written together.
  private static let groupedSettings: [(keys: [String], message: String)] = [
    (["autopoweroff.mode", "autopoweroff.time"], "Both auto-power-off fields are required."),
    (
      ["silentmode.mode", "silentmode.starttime", "silentmode.endtime"],
      "Quiet mode requires a mode, start time and end time."
    ),
  ]

  /// Validates and writes `fields`, then reads the configuration back to confirm the printer kept them.
  func apply(_ fields: [String: String]) throws {
    if fields.isEmpty {
      return
    }
    let capability = try exchange("GetCapability", service: "device")
    try checkModel(capability, message: "This utility only changes settings on Canon G600 series printers.")
    try Self.validate(fields, capability: Self.values(capability))
    try runInJobSession(
      service: "device", requestedID: "00000002",
      missingIDMessage: "The printer did not return a settings session ID."
    ) { connection, id in
      var settings = fields
      settings["jobID"] = id
      _ = try exchange("SetConfiguration", service: "device", fields: settings, connection: connection)
    }
    let actual = Self.values(try exchange("GetConfiguration", service: "device"))
    if fields.contains(where: { actual[$0.key] != $0.value }) {
      try reject("The printer did not retain the requested setting. Refresh and try again.")
    }
  }

  // MARK: - Validation

  private static func validate(_ fields: [String: String], capability allowed: [String: String]) throws {
    for (key, value) in fields where !isAllowed(value, for: key, capability: allowed) {
      try reject("The selected setting is not supported by this printer.")
    }
    for group in groupedSettings {
      let present = group.keys.filter { fields[$0] != nil }
      if !present.isEmpty && present.count != group.keys.count {
        try reject(group.message)
      }
    }
    if fields["silentmode.mode"] == "time" && fields["silentmode.starttime"] == fields["silentmode.endtime"] {
      try reject("Choose different start and end times for scheduled quiet mode.")
    }
  }

  /// Returns whether the printer's capability data allows writing `value` to `key`.
  private static func isAllowed(_ value: String, for key: String, capability allowed: [String: String]) -> Bool {
    if enumeratedSettings.contains(key) {
      return allowed[key]?.components(separatedBy: ",").contains(value) == true
    }
    if quietTimeSettings.contains(key) {
      return allowed[key] != nil && isClockTime(value)
    }
    if key.hasPrefix("setregistration.") {
      return isWithinRange(value, allowed[key] ?? "")
    }
    return false
  }

  /// Whether `value` is an HHMM time on the 24-hour clock.
  private static func isClockTime(_ value: String) -> Bool {
    value.utf8.count == 4 && value.utf8.allSatisfy { (48...57).contains($0) }
      && (Int(value.prefix(2)) ?? 24) < 24 && (Int(value.suffix(2)) ?? 60) < 60
  }

  /// Whether `value` is a canonical integer inside an advertised `lower:upper` range.
  private static func isWithinRange(_ value: String, _ range: String) -> Bool {
    let bounds = range.components(separatedBy: ":")
    guard bounds.count == 2, let number = Int32(value), String(number) == value,
      let lower = Int32(bounds[0]), let upper = Int32(bounds[1])
    else {
      return false
    }
    return (lower...upper).contains(number)
  }
}
