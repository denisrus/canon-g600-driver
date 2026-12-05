import AppKit

extension G680Panel {
  func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(x: x, y: y, width: w, height: h)
  }

  @discardableResult func label(_ text: String, _ frame: NSRect, right: Bool = false) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.frame = frame
    label.font = .systemFont(ofSize: 13)
    label.alignment = right ? .right : .left
    label.lineBreakMode = .byWordWrapping
    label.maximumNumberOfLines = 0
    view!.addSubview(label)
    return label
  }

  @discardableResult func popup(_ key: String, _ frame: NSRect, _ items: [[String]]) -> NSPopUpButton {
    let popup = NSPopUpButton(frame: frame, pullsDown: false)
    popup.identifier = NSUserInterfaceItemIdentifier(key)
    popup.target = self
    popup.action = #selector(popupChanged(_:))
    popup.font = .systemFont(ofSize: 13)
    for item in items {
      popup.addItem(withTitle: item[1])
      popup.lastItem?.representedObject = item[0]
    }
    controls[key] = popup
    view!.addSubview(popup)
    return popup
  }

  func checkbox(_ key: String, _ title: String, _ frame: NSRect, action: Selector = #selector(checkChanged(_:))) {
    let button = NSButton(checkboxWithTitle: title, target: self, action: action)
    button.identifier = NSUserInterfaceItemIdentifier(key)
    button.frame = frame
    button.font = .systemFont(ofSize: 13)
    controls[key] = button
    view!.addSubview(button)
  }

  @discardableResult func slider(
    _ key: String, _ frame: NSRect, label: String, min: Double, max: Double, ticks: Int, cell: NSSliderCell? = nil,
    action: Selector
  ) -> NSSlider {
    let slider = NSSlider(frame: frame)
    if let cell { slider.cell = cell }
    slider.minValue = min
    slider.maxValue = max
    slider.target = self
    slider.action = action
    slider.identifier = NSUserInterfaceItemIdentifier(key)
    slider.numberOfTickMarks = ticks
    slider.allowsTickMarkValuesOnly = ticks > 0
    slider.isContinuous = true
    slider.setAccessibilityLabel(
      String(localized: String.LocalizationValue(label), bundle: Bundle(for: G680Panel.self)))
    controls[key] = slider
    view!.addSubview(slider)
    return slider
  }

  func numberField(_ key: String, _ frame: NSRect, range: ClosedRange<Int>, delegate: NSTextFieldDelegate) {
    let field = NSTextField(frame: frame)
    field.identifier = NSUserInterfaceItemIdentifier(key)
    field.alignment = .center
    field.delegate = delegate
    let format = NumberFormatter()
    format.allowsFloats = false
    format.minimum = NSNumber(value: range.lowerBound)
    format.maximum = NSNumber(value: range.upperBound)
    field.formatter = format
    numberFields[key] = field
    view!.addSubview(field)
  }

  func select(_ key: String, _ value: String) {
    guard let popup = controls[key] as? NSPopUpButton else {
      return
    }

    if let item = popup.itemArray.first(where: { $0.representedObject as? String == value }) {
      popup.select(item)
    }
  }

}
