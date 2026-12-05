import AppKit

/// Borderless extension, stapling margin and side, and mirror printing.
final class PagePanel: G680Panel, NSTextFieldDelegate {
  private static let marginRange = 0...30
  private static let staplingSides = [
    ("Left", "Long-side stapling (Left)"), ("Right", "Long-side stapling (Right)"),
    ("Top", "Short-side stapling (Top)"), ("Bottom", "Short-side stapling (Bottom)"),
  ]
  private static let illustrationKeys = ["BorderlessMinimumPreview", "BorderlessMaximumPreview"]

  init(host: PDEPlugInCallbackProtocol) {
    super.init(
      host: host, name: "Page Processing", identifier: "org.g680native.print.page",
      size: NSSize(width: 500, height: 295),
      keys: ["G680BorderlessLevel", "G680StapleMargin", "G680StapleSide", "G680Mirror"])
  }

  // MARK: - Building

  override func buildControls() {
    buildBorderlessControls()
    buildMarginControls()
    buildStaplingSideControls()
    checkbox("G680Mirror", "Flip Horizontally (Mirror Print)", rect(205, 259, 280, 24))
  }

  private func buildBorderlessControls() {
    label("Borderless Extension:", rect(12, 27, 177, 20), right: true)
    slider(
      "G680BorderlessLevel", rect(205, 20, 260, 28), label: "Borderless Extension", min: 0, max: 3, ticks: 4,
      action: #selector(sliderChanged(_:)))
    borderlessIllustration(Self.illustrationKeys[0], rect(205, 49, 36, 30), maximum: false)
    label("Min", rect(247, 55, 45, 20))
    label("Max", rect(379, 55, 40, 20), right: true)
    borderlessIllustration(Self.illustrationKeys[1], rect(429, 49, 36, 30), maximum: true)
  }

  /// The margin field and its stepper share the `G680StapleMargin` key.
  private func buildMarginControls() {
    label("Margin:", rect(12, 92, 177, 20), right: true)
    numberField("G680StapleMargin", rect(205, 87, 55, 25), range: Self.marginRange, delegate: self)
    let stepper = NSStepper(frame: rect(267, 86, 19, 28))
    stepper.minValue = Double(Self.marginRange.lowerBound)
    stepper.maxValue = Double(Self.marginRange.upperBound)
    stepper.increment = 1
    stepper.valueWraps = false
    stepper.target = self
    stepper.action = #selector(stapleMarginChanged(_:))
    stepper.setAccessibilityLabel("Stapling margin in millimetres")
    controls["G680StapleMargin"] = stepper
    view!.addSubview(stepper)
    numberFields["G680StapleMargin"]!.setAccessibilityLabel("Stapling margin in millimetres")
    label("mm (0–30)", rect(296, 92, 120, 20))
  }

  /// One radio button per side, keyed `G680StapleSide.<side>`.
  private func buildStaplingSideControls() {
    label("Stapling Side:", rect(12, 135, 177, 20), right: true)
    for (index, (side, title)) in Self.staplingSides.enumerated() {
      let button = NSButton(radioButtonWithTitle: title, target: self, action: #selector(stapleSideChanged(_:)))
      let key = "G680StapleSide." + side
      button.identifier = NSUserInterfaceItemIdentifier(key)
      button.frame = rect(205, CGFloat(131 + index * 28), 285, 24)
      button.font = .systemFont(ofSize: 13)
      controls[key] = button
      view!.addSubview(button)
    }
  }

  func borderlessIllustration(_ key: String, _ frame: NSRect, maximum: Bool) {
    let preview = NSImageView(frame: frame)
    preview.image = BorderlessIllustration.image(size: frame.size, maximum: maximum)
    preview.imageScaling = .scaleProportionallyUpOrDown
    preview.setAccessibilityLabel(maximum ? "Maximum borderless extension" : "Minimum borderless extension")
    preview.toolTip =
      maximum
      ? "More extension: more of the photo is cropped at the paper edges."
      : "Less extension: more of the photo is retained at the paper edges."
    controls[key] = preview
    view!.addSubview(preview)
  }

  // MARK: - Refreshing

  override func refreshControls() {
    // Borderless pages have no margins to staple in, so the two groups are mutually exclusive.
    let borderless = (PrintSettings.setting(host, "PageSize") ?? "").contains("Borderless")
    refreshBorderlessControls(enabled: borderless)
    refreshStaplingControls(enabled: !borderless)
    (controls["G680Mirror"] as! NSButton).state = value("G680Mirror", "False") == "True" ? .on : .off
  }

  private func refreshBorderlessControls(enabled: Bool) {
    let level = Int(value("G680BorderlessLevel", "2")) ?? 2
    controls["G680BorderlessLevel"]?.integerValue = min(3, max(0, level))
    controls["G680BorderlessLevel"]?.isEnabled = enabled
    for key in Self.illustrationKeys {
      controls[key]?.alphaValue = enabled ? 1 : 0.4
    }
  }

  private func refreshStaplingControls(enabled: Bool) {
    let margin = clampedMargin(Int(value("G680StapleMargin", "0")) ?? 0)
    controls["G680StapleMargin"]?.integerValue = margin
    controls["G680StapleMargin"]?.isEnabled = enabled
    numberFields["G680StapleMargin"]?.integerValue = margin
    numberFields["G680StapleMargin"]?.isEnabled = enabled
    let selectedSide = value("G680StapleSide", "Left")
    for (side, _) in Self.staplingSides {
      let button = controls["G680StapleSide." + side] as! NSButton
      button.state = selectedSide == side ? .on : .off
      button.isEnabled = enabled
    }
  }

  private func clampedMargin(_ margin: Int) -> Int {
    min(Self.marginRange.upperBound, max(Self.marginRange.lowerBound, margin))
  }

  // MARK: - Actions

  func controlTextDidEndEditing(_ notification: Notification) {
    guard let field = notification.object as? NSTextField else {
      return
    }
    choose("G680StapleMargin", String(clampedMargin(field.integerValue)))
    refresh()
  }

  @objc func stapleMarginChanged(_ sender: NSStepper) {
    guard !refreshing else {
      return
    }
    choose("G680StapleMargin", String(sender.integerValue))
    refresh()
  }

  @objc func stapleSideChanged(_ sender: NSButton) {
    guard !refreshing, let key = sender.identifier?.rawValue else {
      return
    }
    choose("G680StapleSide", String(key.split(separator: ".").last!))
    refresh()
  }

  @objc func sliderChanged(_ sender: NSSlider) {
    guard !refreshing, let key = sender.identifier?.rawValue else {
      return
    }
    choose(key, String(Int(sender.doubleValue.rounded())))
    refresh()
  }
}
