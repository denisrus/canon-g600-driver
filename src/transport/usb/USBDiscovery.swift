import Darwin
import Foundation

// Used by Printer Utility discovery. Apple's backend owns
// printer-class enumeration and device-ID queries.
// This helper never sends print data or changes the USB configuration.
enum USBDiscovery {
  static func printers(timeout: Double = 3) -> [[String: String]] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/libexec/cups/backend/usb")
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else {
      return []
    }
    let fd = pipe.fileHandleForReading.fileDescriptor
    _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    var data = Data()
    var bytes = [UInt8](repeating: 0, count: 8192)
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while true {
      let count = Darwin.read(fd, &bytes, bytes.count)
      if count > 0 {
        data.append(contentsOf: bytes.prefix(count))
        if data.count > 262144 {
          process.terminate()
          break
        }
      } else if !process.isRunning {
        break
      } else if ProcessInfo.processInfo.systemUptime >= deadline {
        process.terminate()
        break
      } else {
        usleep(10000)
      }
    }
    // Do not let an unresponsive backend keep the utility waiting indefinitely.
    if process.isRunning {
      usleep(20000)
      if process.isRunning {
        kill(process.processIdentifier, SIGKILL)
      }
    }
    process.waitUntilExit()
    return parse(String(decoding: data, as: UTF8.self))
  }

  static func parse(_ output: String) -> [[String: String]] {
    var seen = Set<String>()
    var result: [[String: String]] = []
    for line in output.split(separator: "\n") {
      guard let fields = tokens(String(line)), fields.count >= 4,
        fields[0] == "direct", let address = URLComponents(string: fields[1]),
        address.scheme == "usb", address.host == "Canon", address.user == nil,
        address.password == nil, address.fragment == nil,
        G600Series.isDeviceModel(String(address.path.dropFirst())),
        seen.insert(fields[1]).inserted
      else {
        continue
      }
      // The optional fifth field is the standard IEEE-1284 device ID. Prefer
      // its model over the backend's make/model text or generic URI path.
      let deviceID = fields.count > 4 ? fields[4] : ""
      let deviceModels = deviceID.split(separator: ";").compactMap { field -> String? in
        let pair = field.split(separator: ":", maxSplits: 1)
        guard pair.count == 2, ["MDL", "MODEL"].contains(pair[0].uppercased()) else {
          return nil
        }
        return String(pair[1])
      }
      let model = G600Series.model(in: deviceModels + [fields[2], address.path]) ?? G600Series.name
      result.append(["name": model, "model": model, "uri": fields[1], "connection": "USB"])
    }
    return result
  }

  // CUPS backend records use whitespace-separated, quoted fields with escapes.
  static func tokens(_ line: String) -> [String]? {
    var fields: [String] = []
    var value = ""
    var quoted = false
    var escaped = false
    var started = false
    for character in line {
      if escaped {
        value.append(character)
        escaped = false
        started = true
      } else if character == "\\" {
        escaped = true
        started = true
      } else if character == "\"" {
        quoted.toggle()
        started = true
      } else if character.isWhitespace && !quoted {
        if started {
          fields.append(value)
          value = ""
          started = false
        }
      } else {
        value.append(character)
        started = true
      }
    }
    if quoted || escaped {
      return nil
    }
    if started {
      fields.append(value)
    }
    return fields
  }
}
