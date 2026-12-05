import Foundation

#if G680_SETTINGS_CLI
  /// `g680-settings`: reads printer settings, or changes the drying level, for diagnostics and tests.
  @main
  private enum SettingsCLI {
    static let usage = """
      Usage: g680-settings HOST_OR_USB_URI read|capability|print-capability|verify-current [PORT]
             g680-settings HOST_OR_USB_URI set-drying LEVEL [PORT]

      """

    static func main() {
      let args = CommandLine.arguments
      do {
        if args.count == 6 && args[1] == "127.0.0.1" && args[2] == "fixture-action" {
          try runFixtureAction(args)
          return
        }
        guard (3...5).contains(args.count) else {
          fputs(usage, stderr)
          exit(2)
        }
        print(try runCommand(args).xmlString)
      } catch {
        fputs(error.localizedDescription + "\n", stderr)
        exit(1)
      }
    }

    /// Test hook: `127.0.0.1 fixture-action perform ACTION PORT` or `… apply JSON_FIELDS PORT`.
    private static func runFixtureAction(_ args: [String]) throws {
      let client = G680DeviceSettings(host: args[1], port: Int32(args[5]) ?? 0)
      if args[3] == "perform" {
        try client.perform(args[4])
        return
      }
      guard let fields = try JSONSerialization.jsonObject(with: Data(args[4].utf8)) as? [String: String] else {
        throw SettingsFailure(message: "Invalid fixture fields")
      }
      try client.apply(fields)
    }

    /// Runs one command and returns the document to print.
    private static func runCommand(_ args: [String]) throws -> XMLElement {
      let action = args[2]
      let setDrying = action == "set-drying"
      if setDrying && args.count < 4 {
        exit(2)
      }
      // The optional port follows the drying level when there is one.
      let portIndex = setDrying ? 4 : 3
      let port = args.count == portIndex + 1 ? Int32(args[portIndex]) ?? 0 : 80
      let client = G680DeviceSettings(host: args[1], port: port)
      switch action {
      case "set-drying":
        try client.apply(["drylevel": args[3]])
        return try client.read("GetConfiguration", service: "device")
      case "verify-current":
        // Rewrites the current drying level, exercising a full write and read-back.
        let values = G680DeviceSettings.values(try client.read("GetConfiguration", service: "device"))
        guard let drying = values["drylevel"] else {
          throw SettingsFailure(message: "Unknown action")
        }
        try client.apply(["drylevel": drying])
        return try client.read("GetConfiguration", service: "device")
      case "read":
        return try client.read("GetConfiguration", service: "device")
      case "capability":
        return try client.read("GetCapability", service: "device")
      case "print-capability":
        return try client.read("GetCapability", service: "print")
      default:
        throw SettingsFailure(message: "Unknown action")
      }
    }
  }
#endif
