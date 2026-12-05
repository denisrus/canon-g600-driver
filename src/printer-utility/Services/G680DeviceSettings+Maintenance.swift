import Foundation

/// Maintenance, ink counter and power actions.
extension G680DeviceSettings {
  /// A maintenance action's CHMP operation and `type` identifier.
  private static let maintenanceActionTable: [String: (operation: String, type: String)] = [
    "clean": ("Cleaning", "regular"), "deep-clean": ("Cleaning", "deep"),
    "ink-flush": ("Cleaning", "choke"),
    "nozzle-check": ("TestPrint", "nozzle_check"),
    "auto-align": ("TestPrint", "auto_registration"),
    "alignment-values": ("TestPrint", "regi_check"),
    "manual-align-1": ("TestPrint", "manual_registration"),
    "manual-align-2": ("TestPrint", "manual_registration"),
    "roller-clean": ("RollerCleaning", "roller"), "bottom-clean": ("RollerCleaning", "platen"),
  ]
  private static let resetInkPrefix = "reset-ink:"
  private static let resettableInks = ["all", "BK", "C", "M", "Y", "GY", "R"]

  /// Runs a maintenance or power action. Success means the printer accepted the request, not that it has
  /// finished; the UI shows preparation instructions first.
  func perform(_ action: String) throws {
    do {
      try performAction(action)
    } catch {
      throw SettingsFailure(
        message:
          "\(error.localizedDescription) If the connection was lost after sending an action, check the printer before retrying; it may already be running."
      )
    }
  }

  private func performAction(_ action: String) throws {
    let isInkReset = action.hasPrefix(Self.resetInkPrefix)
    guard Self.maintenanceActionTable[action] != nil || isInkReset || action == "power-off" else {
      throw SettingsFailure(message: "Unsupported utility action.")
    }
    let capability = try exchange("GetCapability", service: "device")
    try checkModel(capability, message: "This utility only performs maintenance on Canon G600 series printers.")
    if action == "power-off" {
      _ = try exchange("PowerOff", service: "device")
      return
    }
    let request =
      isInkReset
      ? try Self.inkResetRequest(color: String(action.dropFirst(Self.resetInkPrefix.count)), capability: capability)
      : try maintenanceRequest(for: action)
    try run(request)
  }

  // MARK: - Requests

  /// The operation, session and fields needed to carry out one utility action.
  private struct ActionRequest {
    let service: String
    let operation: String
    let sessionID: String
    var fields: [String: String]
    /// Maintenance jobs announce the host and time before running; ink resets do not.
    let sendsJobConfiguration: Bool
  }

  private static func inkResetRequest(color: String, capability: XMLElement) throws -> ActionRequest {
    let advertised = capability.elements(forLocalName: "ResetCounter", uri: CHMPNamespace.vendor)
      .flatMap { $0.elements(forLocalName: "type", uri: CHMPNamespace.vendor) }
      .filter { $0.attribute(forName: "id")?.stringValue == "ink" }
      .flatMap { $0.elements(forLocalName: "resetink", uri: CHMPNamespace.vendor) }
      .contains { ($0.stringValue ?? "").components(separatedBy: ",").contains(color) }
    guard advertised, resettableInks.contains(color) else {
      throw SettingsFailure(message: "This ink counter cannot be reset on this printer.")
    }
    return ActionRequest(
      service: "device", operation: "VendorCmd", sessionID: "00000003",
      fields: ["vcn:ijoperation": "ResetCounter", "resetink": color], sendsJobConfiguration: false)
  }

  /// Builds the request for an advertised maintenance action. Cleaning always covers all inks and
  /// test prints always use the rear tray.
  private func maintenanceRequest(for action: String) throws -> ActionRequest {
    let spec = Self.maintenanceActionTable[action]!
    let service = "maintenance"
    let advertised = Self.maintenanceActions(try exchange("GetCapability", service: service))
    guard let descriptor = advertised[spec.operation + "." + spec.type] else {
      throw SettingsFailure(message: "This maintenance action is not advertised by the printer.")
    }
    let options = Self.values(try XMLElement(xmlString: descriptor))
    var fields = ["type": spec.type]
    if spec.operation == "Cleaning" {
      try Self.require("all", in: options["inkgroup"], else: "The printer does not support cleaning all inks.")
      fields["inkgroup"] = "all"
    } else {
      try Self.require(
        "inputbin_p1", in: options["inputbin"], else: "The printer does not advertise rear-tray maintenance.")
      fields["inputbin"] = "inputbin_p1"
    }
    if action.hasPrefix("manual-align-") {
      fields["id"] = action.hasSuffix("1") ? "1" : "2"
    }
    return ActionRequest(
      service: service, operation: spec.operation, sessionID: "00000003", fields: fields,
      sendsJobConfiguration: true)
  }

  /// Rejects the action unless the comma-separated `list` contains `choice`.
  private static func require(_ choice: String, in list: String?, else message: String) throws {
    if !(list ?? "").components(separatedBy: ",").contains(choice) {
      try reject(message)
    }
  }

  private func run(_ request: ActionRequest) throws {
    try runInJobSession(
      service: request.service, requestedID: request.sessionID,
      missingIDMessage: "The printer did not return a maintenance session ID."
    ) { connection, id in
      if request.sendsJobConfiguration {
        _ = try exchange(
          "SetJobConfiguration", service: request.service,
          fields: ["jobID": id, "datetime": Self.jobTimestamp(), "vcn:host_environment": "mac"],
          connection: connection)
      }
      var fields = request.fields
      fields["jobID"] = id
      _ = try exchange(request.operation, service: request.service, fields: fields, connection: connection)
    }
  }

  private static func jobTimestamp() -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyyMMddHHmmss"
    return format.string(from: Date())
  }
}
