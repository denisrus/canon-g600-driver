import AppKit

/// Colour balance, brightness, contrast and monochrome tone, with the Windows-style preview.
final class ColorPanel: G680Panel, NSTextFieldDelegate {
  private var preview: G680ColorPreview!
  /// Whether the user picked a tone that the Tone menu shows as Custom.
  private var customTone = false
  /// The six printer-side adjustments, in the order the firmware expects them.
  private static let adjustmentKeys = [
    "G680Cyan", "G680Magenta", "G680Yellow", "G680Brightness", "G680Contrast", "G680Tone",
  ]
  private static let tonePresets = [["N30", "Cool Tone"], ["P0", "Black and White"], ["P30", "Warm Tone"]]
  private static let correctionChoices = [["Off", "Off"], ["Auto", "Automatic"], ["On", "On"]]

  init(host: PDEPlugInCallbackProtocol) {
    super.init(
      host: host, name: "Color Options", identifier: "org.g680native.print.color",
      size: NSSize(width: 540, height: 410),
      keys: Self.adjustmentKeys + ["G680PreviewPattern", "G680Sharpness", "G680ImageCorrection"],
      excludingFromSummary: ["G680PreviewPattern"])
  }

  // MARK: - Adjustment values

  /// PPD choices encode a signed adjustment as `P<n>` or `N<n>`.
  private func adjustmentChoice(_ value: Int) -> String {
    let amount = min(50, max(-50, value))
    return "\(amount < 0 ? "N" : "P")\(abs(amount))"
  }

  private func adjustmentValue(_ choice: String) -> Int {
    (Int(choice.dropFirst()) ?? 0) * (choice.hasPrefix("N") ? -1 : 1)
  }

  /// Colour balance only affects colour output and tone only monochrome output.
  private static func adjustment(_ key: String, appliesToGray gray: Bool) -> Bool {
    switch key {
    case "G680Cyan", "G680Magenta", "G680Yellow": !gray
    case "G680Tone": gray
    default: true
    }
  }

  // MARK: - Building

  override func buildControls() {
    buildPreviewControls()
    buildBalanceControls()
    buildToneControls()
    buildCorrectionControls()
  }

  private func buildPreviewControls() {
    preview = G680ColorPreview(frame: rect(20, 20, 144, 184))
    view!.addSubview(preview)
    checkbox("G680PreviewPattern", "View Color Pattern", rect(18, 219, 166, 22))
    let reset = NSButton(title: "Reset Adjustments", target: self, action: #selector(resetAdjustments(_:)))
    reset.frame = rect(18, 255, 155, 28)
    view!.addSubview(reset)
  }

  /// A label, number field and slider for each of cyan, magenta, yellow, brightness and contrast.
  private func buildBalanceControls() {
    for (index, name) in ["Cyan", "Magenta", "Yellow", "Brightness", "Contrast"].enumerated() {
      let key = "G680" + name
      // Brightness and contrast sit a little lower than the colour balance rows.
      let y = CGFloat(20 + index * 45 + (index >= 3 ? 8 : 0))
      label(name + ":", rect(174, y + 4, 105, 20), right: true)
      numberField(key, rect(290, y, 45, 25), range: -50...50, delegate: self)
      slider(key, rect(347, y, 173, 26), label: name, min: -50, max: 50, ticks: 0, action: #selector(sliderChanged(_:)))
    }
  }

  private func buildToneControls() {
    label("Tone:", rect(174, 261, 105, 20), right: true)
    popup("ToneMenu", rect(290, 255, 230, 28), Self.tonePresets + [["Custom", "Custom"]])
    numberField("G680Tone", rect(290, 292, 45, 25), range: -50...50, delegate: self)
    slider(
      "G680Tone", rect(347, 292, 173, 24), label: "Tone", min: -50, max: 50, ticks: 0,
      action: #selector(sliderChanged(_:)))
  }

  private func buildCorrectionControls() {
    label("Sharpening:", rect(168, 335, 111, 20), right: true)
    popup("G680Sharpness", rect(290, 329, 230, 28), Self.correctionChoices)
    label("Image Correction:", rect(130, 375, 149, 20), right: true)
    popup("G680ImageCorrection", rect(290, 369, 230, 28), Self.correctionChoices)
  }

  // MARK: - Refreshing

  override func refreshControls() {
    // Manual controls only apply when the printer, not ColorSync, matches colours.
    let manual = PrintSettings.vendorMatching(host) && value("G680ColorCorrection", "Auto") != "Off"
    let gray = value("ColorModel", "RGB") == "Gray"
    controls["G680Sharpness"]?.isEnabled = manual
    controls["G680ImageCorrection"]?.isEnabled = manual
    let adjustments = refreshAdjustmentControls(manual: manual, gray: gray)
    refreshToneMenu(enabled: manual && gray)
    let pattern = value("G680PreviewPattern", "False") == "True"
    (controls["G680PreviewPattern"] as! NSButton).state = pattern ? .on : .off
    updatePreview(adjustments: manual ? adjustments : G680Adjustments(), gray: gray, pattern: pattern)
  }

  /// Shows the stored adjustments and returns them.
  private func refreshAdjustmentControls(manual: Bool, gray: Bool) -> G680Adjustments {
    var numbers: [Int32] = []
    for key in Self.adjustmentKeys {
      let number = adjustmentValue(value(key, "P0"))
      numbers.append(Int32(number))
      controls[key]?.integerValue = number
      numberFields[key]?.integerValue = number
      let enabled = manual && Self.adjustment(key, appliesToGray: gray)
      controls[key]?.isEnabled = enabled
      numberFields[key]?.isEnabled = enabled
    }
    return G680Adjustments(
      cyan: numbers[0], magenta: numbers[1], yellow: numbers[2], brightness: numbers[3], contrast: numbers[4],
      tone: numbers[5])
  }

  private func refreshToneMenu(enabled: Bool) {
    controls["ToneMenu"]?.isEnabled = enabled
    let tone = value("G680Tone", "P0")
    let isPreset = Self.tonePresets.contains { $0[0] == tone }
    select("ToneMenu", !customTone && isPreset ? tone : "Custom")
    controls["G680Tone"]?.isEnabled = enabled
  }

  /// Previews only the adjustments that apply to the selected colour mode.
  private func updatePreview(adjustments: G680Adjustments, gray: Bool, pattern: Bool) {
    var shown = adjustments
    if gray {
      shown.cyan = 0
      shown.magenta = 0
      shown.yellow = 0
    } else {
      shown.tone = 0
    }
    preview.adjustments = shown
    preview.monochrome = gray
    preview.pattern = pattern
    preview.needsDisplay = true
  }

  // MARK: - Actions

  override func restoreValues() throws {
    customTone = false
    try super.restoreValues()
  }

  override func applyPopupChoice(_ key: String, _ choice: String) {
    guard key == "ToneMenu" else {
      super.applyPopupChoice(key, choice)
      return
    }
    customTone = choice == "Custom"
    if !customTone {
      choose("G680Tone", choice)
    }
  }

  func controlTextDidEndEditing(_ notification: Notification) {
    guard let field = notification.object as? NSTextField, let key = field.identifier?.rawValue else {
      return
    }
    choose(key, adjustmentChoice(field.integerValue))
    refresh()
  }

  @objc func sliderChanged(_ sender: NSSlider) {
    guard !refreshing, let key = sender.identifier?.rawValue else {
      return
    }
    if key == "G680Tone" {
      customTone = true
    }
    choose(key, adjustmentChoice(Int(sender.doubleValue.rounded())))
    refresh()
  }

  @objc func resetAdjustments(_ sender: Any?) {
    for key in Self.adjustmentKeys {
      choose(key, "P0")
    }
    refresh()
  }
}
