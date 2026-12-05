import Foundation

/// Everything the utility reads from a printer when it is selected or refreshed.
struct PrinterSnapshot: Sendable {
  /// Current device settings, keyed as `G680DeviceSettings.values` returns them.
  let current: [String: String]
  /// The allowed values of each device setting.
  let capability: [String: String]
  /// Advertised maintenance actions, keyed as `Operation.type`.
  let maintenance: [String: String]
  let registeredPaper: String
  /// Whether the maintenance capability could not be read; the settings are still usable.
  let maintenanceUnavailable: Bool

  var modelDescription: String { "\(capability["model"] ?? "") · \(capability["firmver"] ?? "")" }

  /// Reads the snapshot over the network or USB. Blocks; call it off the main thread.
  static func read(host: String) throws -> PrinterSnapshot {
    let client = G680DeviceSettings(host: host)
    let capabilityDocument = try client.read("GetCapability", service: "device")
    let configuration = try client.read("GetConfiguration", service: "device")
    let maintenanceDocument = try? client.read("GetCapability", service: "maintenance")
    let registeredPaper = PrinterMediaService.registeredPaper(host)
    let capability = G680DeviceSettings.values(capabilityDocument)
    guard G600Series.isDeviceModel(capability["model"] ?? "") else {
      throw SettingsFailure(message: "The selected queue does not point to a G600 series printer.")
    }
    return PrinterSnapshot(
      current: G680DeviceSettings.values(configuration), capability: capability,
      maintenance: G680DeviceSettings.maintenanceActions(maintenanceDocument), registeredPaper: registeredPaper,
      maintenanceUnavailable: maintenanceDocument == nil)
  }
}
