import AppKit

// Read and normalize host print settings without shared preferences.
enum PrintSettings {
  static func cString<T>(_ tuple: T) -> String {
    var value = tuple
    return withUnsafeBytes(of: &value) {
      String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
    }
  }

  static func nativeSetting(_ host: PDEPlugInCallbackProtocol, _ key: String, _ value: String) -> String {
    guard key == "MediaType", g680_foreign_media(value) != 0 else {
      return value
    }
    return g680_ppd_find_option(host.ppdFile(), key).map { cString($0.pointee.defchoice) } ?? "Plain"
  }

  static func setting(_ host: PDEPlugInCallbackProtocol, _ key: String) -> String? {
    var value: Unmanaged<CFTypeRef>?
    if let settings = host.printSettings(),
      PMPrintSettingsGetValue(settings, key as CFString, &value) == noErr,
      let string = value?.takeUnretainedValue() as? String
    {
      return nativeSetting(host, key, string)
    }
    let ppd = host.ppdFile()
    if let choice = g680_ppd_find_marked_choice(ppd, key) {
      return nativeSetting(host, key, cString(choice.pointee.choice))
    }
    return g680_ppd_find_option(ppd, key).map { cString($0.pointee.defchoice) }
  }

  static func vendorMatching(_ host: PDEPlugInCallbackProtocol) -> Bool {
    var mode: Unmanaged<CFTypeRef>?
    if let settings = host.printSettings() {
      PMPrintSettingsGetValue(settings, g680_color_matching_key(), &mode)
    }
    guard let mode = mode?.takeUnretainedValue() else {
      return true
    }
    return CFGetTypeID(mode) == CFStringGetTypeID() && CFEqual(mode, g680_vendor_matching())
  }

}
