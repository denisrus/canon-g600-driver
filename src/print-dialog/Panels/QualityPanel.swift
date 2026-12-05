import AppKit

private final class QualitySliderCell: NSSliderCell {
  // Keep all five native ticks visible. Restrict the value while the cell tracks the pointer.
  var allowedPositions = 1.0...5.0

  override func closestTickMarkValue(toValue value: Double) -> Double {
    let tick = super.closestTickMarkValue(toValue: value)
    return min(allowedPositions.upperBound, max(allowedPositions.lowerBound, tick))
  }

  override var doubleValue: Double {
    get { super.doubleValue }
    set { super.doubleValue = min(allowedPositions.upperBound, max(allowedPositions.lowerBound, newValue)) }
  }
}

final class QualityPanel: G680Panel {
  private var qualityEndpoints: NSTextField!, qualityFineEndpoint: NSTextField!
  private let qualityTrack = NSRect(x: 178, y: 96, width: 270, height: 25)
  private let tickSpacing: CGFloat = 64
  private var qualityTicks: [NSTextField] = []
  var mediaMenuItems: [MediaChoice]?
  let unsupportedMediaItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

  init(host: PDEPlugInCallbackProtocol) {
    super.init(
      host: host, name: "Quality & Media", identifier: "org.g680native.print.quality",
      size: NSSize(width: 500, height: 240),
      keys: ["MediaType", "ColorModel", "Resolution", "G680Quality", "G680QualityUI", "G680ColorCorrection"],
      excludingFromSummary: ["Resolution", "G680QualityUI"])
  }

  override func buildControls() {
    label("Media Type:", rect(18, 23, 148, 20), right: true)
    popup("MediaType", rect(178, 17, 300, 28), [])

    label("Print Quality:", rect(18, 65, 148, 20), right: true)

    popup(
      "G680QualityUI", rect(178, 59, 270, 28),
      [["Standard", "Standard"], ["High", "High"], ["CustomQuality", "Custom"]])

    let qualitySlider = slider(
      "QualitySlider", qualityTrack, label: "Print Quality", min: 1, max: 5, ticks: 5, cell: QualitySliderCell(),
      action: #selector(sliderChanged(_:)))
    // Validate the final tick after AppKit finishes tracking the drag in the remote print sheet.
    qualitySlider.isContinuous = false
    for i in 0..<5 {
      let tick = label("\(5-i)", rect(qualityTrack.minX - 4 + CGFloat(i) * tickSpacing, 122, 22, 16))
      tick.alignment = .center
      tick.font = .systemFont(ofSize: 11)
      qualityTicks.append(tick)
    }
    qualityEndpoints = label("Fast", rect(178, 139, 80, 18))
    qualityFineEndpoint = label("Fine", rect(368, 139, 80, 18), right: true)
    for endpoint in [qualityEndpoints!, qualityFineEndpoint!] {
      endpoint.font = .systemFont(ofSize: 11)
      endpoint.textColor = .secondaryLabelColor
    }
    checkbox(
      "ColorModel", "Black and White Photo Print", rect(178, 164, 300, 22), action: #selector(colorModelChanged(_:)))
    label("Rendering Intent:", rect(18, 207, 148, 20), right: true)
    popup(
      "G680ColorCorrection", rect(178, 201, 300, 28),
      [["Auto", "Perceptual (Photo)"], ["Off", "No Color Correction"]])
  }

  var qualityIsBorderless: Int32 {
    (PrintSettings.setting(host, "PageSize") ?? "").contains("Borderless") ? 1 : 0
  }

  func chooseQuality(preset: String, requested: String) {
    let media = g680_quality_media(value("MediaType", "Plain"))
    let quality = g680_quality_resolve(media, qualityIsBorderless, requested, preset)
    let effective = String(cString: g680_quality_choice(quality))
    let mode = preset == "Standard" && quality != 3 ? "High" : preset
    guard values["G680QualityUI"] == mode || hostAllowsChoice(mode, for: "G680QualityUI"),
      values["G680Quality"] == effective || hostAllowsChoice(effective, for: "G680Quality")
    else {
      return
    }
    values["G680QualityUI"] = mode
    values["G680Quality"] = effective
  }

  @objc private func colorModelChanged(_ sender: NSButton) {
    choose("ColorModel", sender.state == .on ? "Gray" : "RGB")
    refresh()
  }

  /// Quality 1 is finest and 5 fastest, but the slider runs fast (left) to fine (right).
  private static let sliderTopPosition = 6

  private static func sliderPosition(forQuality quality: Int) -> Int { sliderTopPosition - quality }

  private static func quality(atSliderPosition position: Int) -> Int { sliderTopPosition - position }

  override func refreshControls() {
    buildMediaMenu()
    selectMedia(value("MediaType", ""))
    let media = g680_quality_media(value("MediaType", "Plain"))!
    let borderless = qualityIsBorderless != 0
    let (effective, range) = resolveQualityMode(media: media, borderless: borderless)
    refreshQualityPopup(media: media, borderless: borderless)
    refreshQualitySlider(effective: effective, range: range)
    (controls["ColorModel"] as! NSButton).state = value("ColorModel", "RGB") == "Gray" ? .on : .off
    controls["G680ColorCorrection"]?.isEnabled = PrintSettings.vendorMatching(host)
  }

  /// Normalizes the stored quality settings for the current media and returns the selectable quality range.
  private func resolveQualityMode(
    media: UnsafePointer<G680Media>, borderless: Bool
  ) -> (effective: Int, range: ClosedRange<Int>) {
    let number = g680_quality_number(value("G680Quality", "High"))
    var mode = value("G680QualityUI", "Auto")
    if mode == "Auto" {
      mode = number == 1 ? "CustomQuality" : number == 2 ? "High" : "Standard"
    }
    let effective = g680_quality_resolve(media, borderless ? 1 : 0, value("G680Quality", "High"), mode)
    if mode == "Standard" && effective != 3 {
      mode = "High"
    }
    values["G680Quality"] = String(cString: g680_quality_choice(effective))
    values["G680QualityUI"] = mode
    let fine = Int(borderless ? media.pointee.borderlessMinQuality : media.pointee.minQuality)
    let fast = Int(borderless ? media.pointee.borderlessMaxQuality : media.pointee.maxQuality)
    return (Int(effective), fine...fast)
  }

  private func refreshQualityPopup(media: UnsafePointer<G680Media>, borderless: Bool) {
    let mode = values["G680QualityUI"] ?? "Standard"
    select("G680QualityUI", mode)
    let popup = controls["G680QualityUI"] as! NSPopUpButton
    popup.autoenablesItems = false
    for item in popup.itemArray {
      let key = item.representedObject as! String
      let number = g680_quality_number(key)
      // High and Custom are always offered; a preset needs a quality the media can print.
      item.isEnabled =
        key == "High" || key == "CustomQuality"
        || g680_quality_clamp(media, borderless ? 1 : 0, number) == number
    }
  }

  private func refreshQualitySlider(effective: Int, range: ClosedRange<Int>) {
    let isCustom = values["G680QualityUI"] == "CustomQuality"
    let slider = controls["QualitySlider"] as! NSSlider
    let positions =
      Self.sliderPosition(forQuality: range.upperBound)...Self.sliderPosition(forQuality: range.lowerBound)
    (slider.cell as! QualitySliderCell).allowedPositions = Double(positions.lowerBound)...Double(positions.upperBound)
    if slider.integerValue != Self.sliderPosition(forQuality: effective) {
      slider.integerValue = Self.sliderPosition(forQuality: effective)
    }
    slider.isEnabled = range.count > 1
    slider.setAccessibilityValueDescription(
      "Custom \(effective); available \(range.lowerBound) to \(range.upperBound)")
    slider.isHidden = !isCustom
    for (index, tick) in qualityTicks.enumerated() {
      tick.isHidden = !isCustom
      tick.textColor = range.contains(5 - index) ? .labelColor : .disabledControlTextColor
    }
    qualityEndpoints.isHidden = !isCustom
    qualityFineEndpoint.isHidden = !isCustom
  }

  override func applyPopupChoice(_ key: String, _ choice: String) {
    if key == "G680QualityUI" {
      chooseQuality(preset: choice, requested: value("G680Quality", "High"))
    } else {
      super.applyPopupChoice(key, choice)
    }
  }

  @objc func sliderChanged(_ sender: NSSlider) {
    guard !refreshing else {
      return
    }
    let position = Int(sender.doubleValue.rounded())
    let media = g680_quality_media(value("MediaType", "Plain"))
    let requested = String(
      cString: g680_quality_choice(
        g680_quality_clamp(media, qualityIsBorderless, Int32(Self.quality(atSliderPosition: position)))))
    if values["G680QualityUI"] == "CustomQuality", values["G680Quality"] == requested {
      let settledPosition = Self.sliderPosition(forQuality: Int(g680_quality_number(requested)))
      if position != settledPosition { sender.integerValue = settledPosition }
      return
    }
    chooseQuality(preset: "CustomQuality", requested: requested)
    refresh()
  }

}
