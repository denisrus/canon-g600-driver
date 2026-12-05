import Darwin
import Foundation

/// A single connection to a printer's CHMP settings interface, over either a TCP
/// socket (Wi-Fi) or the USB transport. HTTP framing for sockets lives in
/// `PrinterConnection+HTTP.swift`; the USB transport frames HTTP itself.
final class PrinterConnection {
  enum Limit {
    static let connectTimeoutMilliseconds: Int32 = 3000
    static let ioTimeoutSeconds = 5
    static let maximumBodyBytes = 2 * 1024 * 1024
    static let maximumLineBytes = 8192
    static let maximumHeaderBytes = 16384
    static let maximumSessionTokenBytes = 255
  }

  private var fd: Int32 = -1
  private var usb: OpaquePointer?
  private(set) var chmpSession: String?

  var isUSB: Bool { usb != nil }

  init(host: String, port: Int32) throws {
    if host.hasPrefix("usb://") {
      usb = try Self.openUSB(host)
    } else {
      fd = try Self.openSocket(host: host, port: port)
    }
  }

  deinit {
    if fd >= 0 {
      close(fd)
    }
    if let usb {
      g680_usb_close(usb)
    }
  }

  /// Keeps the session token from a response, after checking it is a short printable token.
  func adoptSession(_ token: String) throws {
    guard !token.isEmpty, token.utf8.count <= Limit.maximumSessionTokenBytes,
      token.utf8.allSatisfy({ (33...126).contains($0) })
    else {
      throw SettingsFailure(message: "Invalid printer session token.")
    }
    chmpSession = token
  }

  // MARK: - Opening

  private static func openUSB(_ uri: String) throws -> OpaquePointer {
    var error = [CChar](repeating: 0, count: 512)
    guard let connection = g680_usb_open(uri, &error, error.count) else {
      throw SettingsFailure(message: String(cString: error))
    }
    return connection
  }

  /// Resolves `host` and returns a connected, configured socket for the first address that answers.
  private static func openSocket(host: String, port: Int32) throws -> Int32 {
    var hints = addrinfo()
    var addresses: UnsafeMutablePointer<addrinfo>?
    hints.ai_socktype = SOCK_STREAM
    guard !host.isEmpty, host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
      (1...65535).contains(port), getaddrinfo(host, String(port), &hints, &addresses) == 0
    else {
      throw SettingsFailure(message: "The printer address could not be resolved.")
    }
    defer {
      freeaddrinfo(addresses)
    }
    var current = addresses
    while let address = current {
      current = address.pointee.ai_next
      if let socketFD = connectedSocket(to: address.pointee) {
        configure(socketFD)
        return socketFD
      }
    }
    throw SettingsFailure(message: "Cannot connect to the printer. Check its power and Wi-Fi connection.")
  }

  /// Connects with a bounded timeout. Returns a blocking socket, or `nil` after closing it on failure.
  private static func connectedSocket(to address: addrinfo) -> Int32? {
    let socketFD = socket(address.ai_family, address.ai_socktype, address.ai_protocol)
    guard socketFD >= 0 else {
      return nil
    }
    _ = fcntl(socketFD, F_SETFL, O_NONBLOCK)
    var result = connect(socketFD, address.ai_addr, address.ai_addrlen)
    if result < 0 && errno == EINPROGRESS && finishesConnecting(socketFD) {
      result = 0
    }
    guard result == 0 else {
      close(socketFD)
      return nil
    }
    _ = fcntl(socketFD, F_SETFL, 0)
    return socketFD
  }

  /// Waits for a non-blocking connect to complete and reports whether it succeeded.
  private static func finishesConnecting(_ socketFD: Int32) -> Bool {
    var pending = pollfd(fd: socketFD, events: Int16(POLLOUT), revents: 0)
    guard poll(&pending, 1, Limit.connectTimeoutMilliseconds) > 0 else {
      return false
    }
    var status: Int32 = 0
    var size = socklen_t(MemoryLayout.size(ofValue: status))
    return getsockopt(socketFD, SOL_SOCKET, SO_ERROR, &status, &size) == 0 && status == 0
  }

  private static func configure(_ socketFD: Int32) {
    var timeout = timeval(tv_sec: Limit.ioTimeoutSeconds, tv_usec: 0)
    var noSignal: Int32 = 1
    let timeoutSize = socklen_t(MemoryLayout<timeval>.size)
    _ = setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, timeoutSize)
    _ = setsockopt(socketFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, timeoutSize)
    _ = setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
  }

  // MARK: - USB

  /// Sends one CHMP request through the USB transport and returns the response body.
  func usbRequest(_ method: String, body: Data = Data()) throws -> Data {
    guard let usb else {
      throw SettingsFailure(message: "A USB connection is required.")
    }
    var error = [CChar](repeating: 0, count: 512)
    var response: UnsafeMutableRawPointer?
    var length = 0
    let success = body.withUnsafeBytes {
      g680_usb_http(
        usb, method, "/canon/ij/command2/port1", "application/octet-stream",
        $0.baseAddress, $0.count, &response, &length, &error, error.count)
    }
    defer {
      free(response)
    }
    guard success != 0, let response else {
      throw SettingsFailure(message: String(cString: error))
    }
    return Data(bytes: response, count: length)
  }

  // MARK: - Socket I/O

  func send(_ data: Data) throws {
    try data.withUnsafeBytes { bytes in
      var done = 0
      while done < bytes.count {
        let written = Darwin.send(fd, bytes.baseAddress!.advanced(by: done), bytes.count - done, 0)
        if written < 0 && errno == EINTR {
          continue
        }
        if written <= 0 {
          try reject("The printer connection ended while sending settings.")
        }
        done += written
      }
    }
  }

  /// Receives exactly `count` bytes.
  func receive(_ count: Int) throws -> Data {
    guard (0...Limit.maximumBodyBytes).contains(count) else {
      throw SettingsFailure(message: "The printer response exceeds the supported size.")
    }
    var data = Data(count: count)
    try data.withUnsafeMutableBytes { bytes in
      var done = 0
      while done < count {
        let n = recv(fd, bytes.baseAddress!.advanced(by: done), count - done, 0)
        if n < 0 && errno == EINTR {
          continue
        }
        if n <= 0 {
          try reject("The printer response was incomplete or timed out. Refresh before trying again.")
        }
        done += n
      }
    }
    return data
  }
}
