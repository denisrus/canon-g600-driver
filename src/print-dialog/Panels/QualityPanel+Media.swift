import AppKit

/// The Media Type menu, grouped under disabled headers like Canon's own dialog.
extension QualityPanel {
  struct MediaChoice: Equatable {
    let key: String
    let title: String
  }

  /// Menu sections and the PPD media keys they contain, in menu order.
  private static let mediaGroups: [(title: String, keys: [String])] = [
    ("Plain Papers", ["Plain", "HighRes"]),
    ("Photo Papers", ["GlossyII", "Luster", "SemiGloss", "Glossy", "Matte", "Photo"]),
    ("Fine Art Papers", ["FineArtRough"]), ("Envelopes", ["Envelope"]),
    ("Hagaki", ["IJHagaki", "Hagaki", "HagakiK"]), ("Greeting Cards", ["Greeting"]),
    ("Card Stock", ["CardStock"]), ("Iron-on Transfers", ["LightFabric", "DarkFabric"]),
    ("Other Papers", ["OtherPhoto"]),
  ]

  private func mediaItems() -> [MediaChoice] {
    guard let option = g680_ppd_find_option(host.ppdFile(), "MediaType") else {
      return []
    }

    return (0..<Int(option.pointee.num_choices)).map { index in
      let choice = option.pointee.choices[index]
      let key = PrintSettings.cString(choice.choice)
      return MediaChoice(key: key, title: PrintSettings.cString(choice.text))
    }
  }

  /// Rebuilds the menu when the PPD's media choices change. Media missing from the PPD are left out.
  func buildMediaMenu() {
    let items = mediaItems()
    guard mediaMenuItems != items else {
      return
    }

    mediaMenuItems = items
    let popup = controls["MediaType"] as! NSPopUpButton
    popup.removeAllItems()
    popup.autoenablesItems = false
    unsupportedMediaItem.isEnabled = false
    popup.menu!.addItem(unsupportedMediaItem)
    let labels = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0.title) })
    for (title, keys) in Self.mediaGroups {
      let choices = keys.filter { labels[$0] != nil }
      guard !choices.isEmpty else { continue }

      let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      header.isEnabled = false
      popup.menu!.addItem(header)
      for key in choices {
        popup.addItem(withTitle: labels[key]!)
        popup.lastItem?.representedObject = key
        popup.lastItem?.indentationLevel = 1
      }
    }
  }

  /// Selects `value`, or shows it as an unsupported saved setting when the menu does not offer it.
  func selectMedia(_ value: String) {
    let popup = controls["MediaType"] as! NSPopUpButton
    if let index = popup.itemArray.firstIndex(where: { $0.representedObject as? String == value }) {
      if popup.indexOfSelectedItem != index {
        popup.selectItem(at: index)
      }
      unsupportedMediaItem.isHidden = true
    } else {
      unsupportedMediaItem.title = "Unsupported saved setting (\(value))"
      unsupportedMediaItem.isHidden = false
      popup.select(unsupportedMediaItem)
    }
  }

}
