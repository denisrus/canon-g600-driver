import Foundation

/// A print queue (or directly connected USB printer) the utility can talk to.
struct PrinterQueue: Equatable {
  /// CUPS queue name, or `USB:<uri>` for a printer found without a queue.
  var name: String
  /// Name shown in the printer menu.
  var title: String
  /// Hostname or `usb://` address used to reach the printer.
  var host: String
  /// Whether the queue uses this driver's native PPD.
  var isNative = false
  /// The queue's `G680MismatchMode` value, `None` or `Auto`.
  var mismatch = "None"
}

/// Finds the printers the utility can control and stores the utility's per-queue defaults.
enum PrinterQueueStore {
  private static let queueOptions = ["device-uri", "printer-info", "printer-make-and-model", "G680MismatchMode"]

  /// Returns the settings endpoint for a queue's device URI: a hostname for Wi-Fi queues, or the
  /// `usb://` address itself. Utility operations work with a compatible system USB queue too;
  /// printing with our raster filter uses the native PPD selected in macOS Add Printer.
  static func connection(for uri: String, makeAndModel: String = "", resolveBonjour: (String) -> String? = bonjourHost)
    -> String?
  {
    guard let address = URLComponents(string: uri), address.user == nil,
      address.password == nil, address.fragment == nil
    else {
      return nil
    }
    switch address.scheme ?? "" {
    case "dnssd", "ipp", "ipps", "socket":
      return networkHost(address, uri: uri, makeAndModel: makeAndModel, resolveBonjour: resolveBonjour)
    case "usb":
      var identity = G680USBAddress()
      return g680_usb_address(uri, &identity) != 0 ? uri : nil
    default:
      return nil
    }
  }

  /// System-added Wi-Fi queues use the standard transports, even when they select our PPD.
  /// Identify them by model metadata, not an editable title.
  private static func networkHost(
    _ address: URLComponents, uri: String, makeAndModel: String, resolveBonjour: (String) -> String?
  ) -> String? {
    guard makeAndModel.lowercased().contains("canon"), G600Series.model(in: [makeAndModel]) != nil else {
      return nil
    }
    if address.scheme == "dnssd" {
      return resolveBonjour(uri)
    }
    guard let host = address.host?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !host.isEmpty,
      !isLocal(host), !host.contains("._tcp")
    else {
      return nil
    }
    return host
  }

  private static func isLocal(_ host: String) -> Bool {
    ["localhost", "localhost.", "::1", "[::1]"].contains(host.lowercased()) || host.hasPrefix("127.")
  }

  private static func bonjourHost(_ uri: String) -> String? {
    var host = [CChar](repeating: 0, count: 1024)
    guard g680_cups_device_host(uri, &host, Int32(host.count)) != 0 else {
      return nil
    }
    return String(cString: host)
  }

  /// Builds the utility's record for a CUPS queue, or returns `nil` for a queue it cannot control.
  static func record(name: String, options: [String: String], resolveBonjour: (String) -> String? = bonjourHost)
    -> PrinterQueue?
  {
    let model = options["printer-make-and-model"] ?? ""
    guard let uri = options["device-uri"],
      let host = connection(for: uri, makeAndModel: model, resolveBonjour: resolveBonjour)
    else {
      return nil
    }
    let title = options["printer-info"] ?? name
    return PrinterQueue(
      name: name, title: uri.hasPrefix("usb://") ? title + " (USB)" : title, host: host,
      isNative: model.hasSuffix("(Native)"), mismatch: options["G680MismatchMode"] ?? "None")
  }

  // MARK: - Discovery

  /// All controllable CUPS queues, followed by connected USB printers that have no queue.
  static func queues() -> [PrinterQueue] {
    let queues = cupsQueues()
    return queues + unqueuedUSBPrinters(excluding: queues)
  }

  private static func cupsQueues() -> [PrinterQueue] {
    var destinations: UnsafeMutablePointer<cups_dest_t>?
    let count = g680_cups_get_dests(&destinations)
    defer {
      cupsFreeDests(count, destinations)
    }
    guard let destinations, count > 0 else {
      return []
    }
    return (0..<Int(count)).compactMap { index in
      let dest = destinations.advanced(by: index)
      guard dest.pointee.instance == nil else {
        return nil
      }
      var options: [String: String] = [:]
      for key in queueOptions {
        options[key] = option(dest, key)
      }
      return record(name: String(cString: dest.pointee.name), options: options)
    }
  }

  /// macOS can expose its automatic queue as an ipp/ippusb service URI, with no serial in CUPS
  /// attributes. Enumerate connected USB printers directly rather than guessing their identity
  /// from a display name or hostname.
  private static func unqueuedUSBPrinters(excluding queues: [PrinterQueue]) -> [PrinterQueue] {
    var result: [PrinterQueue] = []
    for device in USBDiscovery.printers() {
      guard let uri = device["uri"], let host = connection(for: uri),
        !(queues + result).contains(where: { $0.host == host })
      else {
        continue
      }
      result.append(
        PrinterQueue(name: "USB:" + uri, title: (device["name"] ?? "Canon G600 series") + " (USB)", host: host))
    }
    return result
  }

  private static func option(_ dest: UnsafeMutablePointer<cups_dest_t>, _ name: String) -> String? {
    cupsGetOption(name, dest.pointee.num_options, dest.pointee.options).map { String(cString: $0) }
  }

  // MARK: - Queue defaults

  /// Saves the queue's paper-mismatch default in the user's CUPS options.
  static func saveMismatch(_ name: String, _ value: String) -> Bool {
    var destinations: UnsafeMutablePointer<cups_dest_t>?
    let count = g680_cups_get_dests(&destinations)
    defer {
      cupsFreeDests(count, destinations)
    }
    guard let dest = g680_cups_get_dest(name, count, destinations) else {
      return false
    }
    return saveMismatch(value, destination: dest) { g680_cups_set_dests(count, destinations) }
  }

  static func saveMismatch(_ value: String, destination dest: UnsafeMutablePointer<cups_dest_t>, persist: () -> Int32)
    -> Bool
  {
    dest.pointee.num_options = cupsAddOption(
      "G680MismatchMode", value, dest.pointee.num_options, &dest.pointee.options)
    return persist() == 0
  }
}
