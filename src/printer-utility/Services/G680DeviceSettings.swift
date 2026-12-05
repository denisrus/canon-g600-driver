import Foundation

/// Reads and changes printer settings and runs maintenance actions using Canon's CHMP command protocol.
///
/// Settings changes live in `G680DeviceSettings+Configuration.swift` and maintenance actions in
/// `G680DeviceSettings+Maintenance.swift`; `CHMPCommand` encodes and decodes the documents.
final class G680DeviceSettings {
  let host: String
  let port: Int32

  init(host: String, port: Int32 = 80) {
    self.host = host
    self.port = port
  }

  /// Reads one of the printer's configuration, capability or status documents.
  func read(_ operation: String, service: String) throws -> XMLElement {
    guard ["GetConfiguration", "GetCapability", "GetStatus"].contains(operation),
      ["device", "print", "maintenance"].contains(service)
    else {
      throw SettingsFailure(message: "Unsupported settings read.")
    }
    return try exchange(operation, service: service)
  }

  // MARK: - Reading responses

  /// Flattens a parameter set into dotted keys, matching the field keys `CHMPCommand` encodes.
  static func values(_ parameters: XMLElement?) -> [String: String] {
    var values: [String: String] = [:]
    func collect(_ node: XMLElement, prefix: String) {
      for case let item as XMLElement in node.children ?? [] where item.uri == CHMPNamespace.common {
        let key = valueKey(for: item, prefix: prefix)
        if (item.children ?? []).contains(where: { $0.kind == .element }) {
          collect(item, prefix: key + ".")
        } else {
          values[key] = (item.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
      }
    }

    if let parameters {
      collect(parameters, prefix: "")
    }
    return values
  }

  /// Registration groups are keyed by their `id`, and registration items by their `sign`.
  private static func valueKey(for item: XMLElement, prefix: String) -> String {
    let name = item.localName ?? ""
    if name == "setregistration" {
      return prefix + name + "." + (item.attribute(forName: "id")?.stringValue ?? "")
    }
    if name == "item", let sign = item.attribute(forName: "sign")?.stringValue {
      return prefix + sign
    }
    return prefix + name
  }

  /// Returns each advertised maintenance action as `Operation.type`, mapped to its descriptor XML.
  static func maintenanceActions(_ parameters: XMLElement?) -> [String: String] {
    var result: [String: String] = [:]
    for operation in ["Cleaning", "RollerCleaning", "TestPrint"] {
      let groups = parameters?.elements(forLocalName: operation, uri: CHMPNamespace.common) ?? []
      for type in groups.flatMap({ $0.elements(forLocalName: "type", uri: CHMPNamespace.common) }) {
        guard let value = type.attribute(forName: "value")?.stringValue, !value.isEmpty else {
          continue
        }
        let descriptor = type.copy() as! XMLElement
        descriptor.addNamespace(XMLNode.namespace(withName: "ivec", stringValue: CHMPNamespace.common) as! XMLNode)
        result[operation + "." + value] = descriptor.xmlString
      }
    }
    return result
  }

  // MARK: - Exchanges

  /// Sends one command and returns the parameter set of the printer's accepted response.
  func exchange(
    _ operation: String, service: String, fields: [String: String] = [:], connection: PrinterConnection? = nil
  ) throws -> XMLElement {
    let connection = try connection ?? PrinterConnection(host: host, port: port)
    let body = CHMPCommand.encode(operation, service: service, fields: fields)
    let response =
      connection.isUSB
      ? try usbExchange(body, connection: connection)
      : try networkExchange(body, connection: connection, label: "\(operation) \(service)")
    return try CHMPCommand.decode(response, operation: operation, service: service)
  }

  /// Over USB the transport frames HTTP and carries the session token.
  private func usbExchange(_ body: Data, connection: PrinterConnection) throws -> Data {
    _ = try connection.usbRequest("POST", body: body)
    return try connection.usbRequest("GET")
  }

  /// Over Wi-Fi the command is POSTed and its response fetched with a GET on the same socket.
  private func networkExchange(_ body: Data, connection: PrinterConnection, label: String) throws -> Data {
    try connection.send(Data((requestHeaders("POST", connection) + "Content-Length: \(body.count)\r\n\r\n").utf8))
    try connection.send(body)
    // CHMP POST acknowledgement may omit a body length. GET must use the same socket.
    _ = try connection.body(connection.headers(), required: false)
    try connection.send(Data((requestHeaders("GET", connection) + "\r\n").utf8))
    let response = try connection.body(connection.headers(), required: true)
    if getenv("G680_SETTINGS_TRACE") != nil {
      fputs("\(label): \(String(decoding: response, as: UTF8.self))\n", stderr)
    }
    return response
  }

  /// CHMP request headers, including the session token from the connection's latest response.
  private func requestHeaders(_ method: String, _ connection: PrinterConnection) -> String {
    let address = host.contains(":") ? "[\(host)]" : host
    let session = connection.chmpSession.map { "X-CHMP-Session: \($0)\r\n" } ?? ""
    return "\(method) /canon/ij/command2/port1 HTTP/1.1\r\n" + "Host: \(address):\(port)\r\n"
      + "Content-Type: application/octet-stream\r\n" + "X-CHMP-Version: 1.3.0\r\n" + "X-CHMP-Timeout: 5\r\n"
      + "Connection: Keep-Alive\r\n" + session
  }

  // MARK: - Shared checks and sessions

  /// Refuses to change a printer whose capability document names a model outside the G600 series.
  func checkModel(_ capability: XMLElement, message: String) throws {
    if !G600Series.isDeviceModel(Self.values(capability)["model"] ?? "") {
      try reject(message)
    }
  }

  /// Runs `work` inside a StartJob/EndJob session on one connection. EndJob is always attempted and
  /// the first failure is preserved; a NotStart reply means no session remains to end.
  func runInJobSession(service: String, requestedID: String, missingIDMessage: String, work: (PrinterConnection, String) throws -> Void) throws {
    let connection = try PrinterConnection(host: host, port: port)
    var jobID: String?
    var primary: Error?
    do {
      let start = try exchange("StartJob", service: service, fields: ["jobID": requestedID, "bidi": "1", "job_description": UUID().uuidString], connection: connection)
      jobID = Self.values(start)["jobID"]
      guard let id = jobID, !id.isEmpty else {
        throw SettingsFailure(message: missingIDMessage)
      }
      try work(connection, id)
    } catch { primary = error }
      
    if let id = jobID, !id.isEmpty {
      do {
        _ = try exchange("EndJob", service: service, fields: ["jobID": id], connection: connection)
      } catch {
        if (error as? SettingsFailure)?.detail != "NotStart", primary == nil {
          primary = error
        }
      }
    }
      
    if let primary {
      throw primary
    }
  }
}
