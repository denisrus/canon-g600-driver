import Foundation

/// Bounded HTTP/1.1 response framing for the socket transport.
extension PrinterConnection {
  /// Reads one CRLF-terminated line without its terminator.
  func line() throws -> String {
    var data = Data()
    while data.count < Limit.maximumLineBytes {
      let byte = try receive(1)
      data.append(byte)
      if byte.first == 10 {
        guard let line = String(data: data, encoding: .ascii), line.hasSuffix("\r\n") else {
          throw SettingsFailure(message: "Invalid HTTP framing from the printer.")
        }
        return String(decoding: data.dropLast(2), as: UTF8.self)
      }
    }
    throw SettingsFailure(message: "The printer returned an oversized HTTP header.")
  }

  /// Reads a successful response's status line and headers, keyed in lower case, and adopts any
  /// CHMP session token it carries.
  func headers() throws -> [String: String] {
    let status = try line()
    try Self.checkStatus(status)
    var result: [String: String] = [:]
    var length = status.count
    while true {
      let header = try line()
      length += header.count
      if length > Limit.maximumHeaderBytes {
        try reject("The printer returned oversized HTTP headers.")
      }
      if header.isEmpty {
        break
      }
      let (key, value) = try Self.split(header)
      if result[key] != nil {
        try reject("The printer returned duplicate HTTP headers.")
      }
      result[key] = value
    }
    if let token = result["x-chmp-session"] {
      try adoptSession(token)
    }
    return result
  }

  /// Reads the body framed by `headers`. An unframed body is empty unless `required`.
  func body(_ headers: [String: String], required: Bool) throws -> Data {
    if headers["transfer-encoding"]?.lowercased() == "chunked" {
      return try chunkedBody()
    }
    if let length = headers["content-length"] {
      return try lengthDelimitedBody(length)
    }
    if required {
      try reject("The printer did not frame its settings response.")
    }
    return Data()
  }

  // MARK: - Helpers

  private static func checkStatus(_ status: String) throws {
    let parts = status.components(separatedBy: " ")
    guard parts.count >= 2, parts[0].hasPrefix("HTTP/1.") else {
      throw SettingsFailure(message: "Invalid response from the printer.")
    }
    guard parts[1] == "200" else {
      throw SettingsFailure(
        message: parts[1] == "409"
          ? "The printer's settings interface is busy. Finish the other printer operation and refresh."
          : "The printer rejected the settings request (\(status)).")
    }
  }

  private static func split(_ header: String) throws -> (key: String, value: String) {
    guard let colon = header.firstIndex(of: ":") else {
      throw SettingsFailure(message: "Invalid HTTP header from the printer.")
    }
    let value = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    return (header[..<colon].lowercased(), value)
  }

  /// Reads chunks until the terminating zero-length chunk. Trailers are not accepted.
  private func chunkedBody() throws -> Data {
    var data = Data()
    while true {
      let number = try line().components(separatedBy: ";")[0]
      let scanner = Scanner(string: number)
      var count: UInt64 = 0
      guard scanner.scanHexInt64(&count), scanner.isAtEnd,
        count <= UInt64(Limit.maximumBodyBytes - data.count)
      else {
        throw SettingsFailure(message: "Invalid chunk length in the printer response.")
      }
      if count == 0 {
        if try !line().isEmpty {
          try reject("Unexpected HTTP trailers from the printer.")
        }
        return data
      }
      data.append(try receive(Int(count)))
      if try receive(2) != Data("\r\n".utf8) {
        try reject("Invalid chunk framing in the printer response.")
      }
    }
  }

  private func lengthDelimitedBody(_ length: String) throws -> Data {
    let scanner = Scanner(string: length)
    var count: Int64 = 0
    guard scanner.scanInt64(&count), scanner.isAtEnd, (0...Int64(Limit.maximumBodyBytes)).contains(count) else {
      throw SettingsFailure(message: "Invalid response length.")
    }
    return try receive(Int(count))
  }
}
