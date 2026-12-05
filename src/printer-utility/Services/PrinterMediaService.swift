import Foundation

/// Reads the paper currently registered in the printer's rear tray.
enum PrinterMediaService {
  static let unavailableMessage = "Rear tray registration is unavailable."

  /// Display names of the IPP media types the printer reports, including Canon's AirPrint names.
  private static let mediaLabels = [
    "stationery": "Plain Paper", "photographic": "Photo Paper", "envelope": "Envelope",
    "com.canon.mtgr": "Photo Paper Plus Glossy II",
    "com.canon.mtsemisuper": "Photo Paper Plus Semi-gloss",
    "com.canon.mtluster": "Photo Paper Pro Luster", "com.canon.mtmat": "Matte Photo Paper",
    "com.canon.mtglossy": "Glossy Photo Paper", "com.canon.mthires": "High Resolution Paper",
    "com.canon.mtgreeting": "Inkjet Greeting Card", "com.canon.mtcardstock": "Card Stock",
  ]

  /// Describes the rear tray's registered paper, or explains that it is unavailable.
  static func registeredPaper(_ host: String) -> String {
    guard let response = attributes(host, ["media-col-ready"]) else {
      return unavailableMessage
    }
    defer {
      ippDelete(response)
    }
    guard ippGetStatusCode(response).rawValue <= IPP_STATUS_OK_EVENTS_COMPLETE.rawValue,
      let ready = ippFindAttribute(response, "media-col-ready", IPP_TAG_BEGIN_COLLECTION),
      let media = ippGetCollection(ready, 0)
    else {
      return unavailableMessage
    }
    return "Registered in rear tray: " + mediaName(media) + mediaSize(media)
  }

  private static func mediaName(_ media: OpaquePointer) -> String {
    let keyword = ippGetString(ippFindAttribute(media, "media-type", IPP_TAG_KEYWORD), 0, nil).map {
      String(cString: $0)
    }
    return keyword.map { mediaLabels[$0] ?? $0 } ?? "Unspecified paper"
  }

  /// The paper size suffix, in inches when both sides are whole inches and in millimetres otherwise.
  private static func mediaSize(_ media: OpaquePointer) -> String {
    let dimensions = ippGetCollection(ippFindAttribute(media, "media-size", IPP_TAG_BEGIN_COLLECTION), 0)
    let width = ippGetInteger(ippFindAttribute(dimensions, "x-dimension", IPP_TAG_INTEGER), 0)
    let height = ippGetInteger(ippFindAttribute(dimensions, "y-dimension", IPP_TAG_INTEGER), 0)
    guard width > 0 && height > 0 else {
      return ""
    }
    if width % 2540 == 0 && height % 2540 == 0 {
      return " · \(width / 2540) × \(height / 2540) in"
    }
    return String(format: " · %.1f × %.1f mm", Double(width) / 100, Double(height) / 100)
  }

  // MARK: - IPP

  /// Calls `body` with temporary, NUL-terminated copies of `strings`.
  private static func withCStrings<Result>(
    _ strings: [String], _ body: ([UnsafePointer<CChar>?]) -> Result
  ) -> Result {
    let copies = strings.map { strdup($0)! }
    defer {
      for copy in copies {
        free(copy)
      }
    }
    return body(copies.map { UnsafePointer($0) })
  }

  /// Sends Get-Printer-Attributes over USB or to the printer's IPP endpoint on the network.
  private static func attributes(_ host: String, _ attributes: [String]) -> OpaquePointer? {
    if host.hasPrefix("usb://") {
      return withCStrings(attributes) { pointers in
        var pointers = pointers
        return g680_usb_attributes(host, &pointers, Int32(pointers.count))
      }
    }
    guard
      let http = httpConnect2(host, 631, nil, AF_UNSPEC, HTTP_ENCRYPTION_IF_REQUESTED, 1, 3000, nil)
    else {
      return nil
    }
    defer {
      httpClose(http)
    }
    httpSetTimeout(http, 3, nil, nil)
    var uri = [CChar](repeating: 0, count: 2048)
    httpAssembleURI(HTTP_URI_CODING_ALL, &uri, Int32(uri.count), "ipp", nil, host, 631, "/ipp/print")
    guard let request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES) else {
      return nil
    }
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", nil, uri)
    withCStrings(attributes) { pointers in
      var pointers = pointers
      ippAddStrings(
        request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes", Int32(pointers.count), nil, &pointers)
    }
    return cupsDoRequest(http, request, "/ipp/print")
  }
}
