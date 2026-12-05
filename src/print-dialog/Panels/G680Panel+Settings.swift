import AppKit

extension G680Panel {
  func value(_ key: String, _ fallback: String) -> String {
    values[key] ?? PrintSettings.setting(host, key) ?? fallback
  }

  @discardableResult func choose(_ key: String, _ value: String) -> Bool {
    guard hostAllowsChoice(value, for: key) else {
      refresh()
      return false
    }
    values[key] = value
    return true
  }

  func hostAllowsChoice(_ choice: String, for key: String) -> Bool {
    guard let ppd = host.ppdFile(), g680_ppd_find_option(ppd, key) != nil else {
      return true
    }
    return host.willChangePPDOptionKeyValue(key, ppdChoice: choice)
  }

  func loadSettings() {
    values.removeAll()
    for key in keys {
      values[key] = PrintSettings.setting(host, key)
    }
  }

  func saveValues() throws {
    guard let settings = host.printSettings() else {
      return
    }
    for key in keys {
      guard let value = values[key] else {
        continue
      }
      if let option = g680_ppd_find_option(host.ppdFile(), key),
        g680_ppd_find_choice(option, value) == nil
      {
        throw NSError(
          domain: "org.g680native.print", code: 1,
          userInfo: [
            NSLocalizedDescriptionKey:
              "Unsupported saved \(PrintSettings.cString(option.pointee.text)): \(value). Reselect this setting in \(panelName())."
          ])
      }
      let status = PMPrintSettingsSetValue(settings, key as CFString, value as CFString, false)
      if status != noErr {
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
      }
      if let ppd = host.ppdFile() {
        g680_ppd_mark_option(ppd, key, value)
      }
    }
  }

  func ppdOptionKeyValueDidChange(_ option: String, ppdChoice choice: String) {
    if keys.contains(option) {
      values[option] = PrintSettings.nativeSetting(host, option, choice)
    }
    refresh()
  }

  func summaryInfo() -> [String: String]? {
    var result: [String: String] = [:]
    for key in summaryKeys {
      if let option = g680_ppd_find_option(host.ppdFile(), key),
        let choice = g680_ppd_find_choice(option, value(key, ""))
      {
        result[PrintSettings.cString(option.pointee.text)] = PrintSettings.cString(
          choice.pointee.text)
      }
    }
    return result
  }

}
