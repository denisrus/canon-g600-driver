import AppKit

/// Shows the colour adjustments applied to a sample photo or test pattern.
///
/// Follows the G600 Windows sample preview. This is a display approximation; actual
/// colour/monochrome rendering happens in printer firmware.
final class G680ColorPreview: NSView {
  var adjustments = G680Adjustments()
  var monochrome = false
  var pattern = false

  private static let bitmapWidth = 288
  private static let bitmapHeight = 360
  private static let sampleImage: NSImage? = {
    guard let url = Bundle(for: G680ColorPreview.self).url(forResource: "color-preview-sample", withExtension: "png")
    else {
      return nil
    }
    return NSImage(contentsOf: url)
  }()

  /// Renders the preview at its native size. Exposed to Objective-C for the panel tests.
  @objc func previewBitmap() -> NSBitmapImageRep? {
    let w = Self.bitmapWidth
    let h = Self.bitmapHeight
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 4,
        bitsPerPixel: 32), let data = bitmap.bitmapData
    else {
      return nil
    }
    if !pattern {
      guard Self.drawSample(into: bitmap) else {
        return nil
      }
    }
    applyAdjustments(to: data, width: w, height: h)
    return bitmap
  }

  private static func drawSample(into bitmap: NSBitmapImageRep) -> Bool {
    guard let sample = sampleImage, let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
      return false
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    sample.draw(
      in: NSRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh), from: .zero, operation: .copy,
      fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return true
  }

  /// Replaces each RGBA pixel with its adjusted colour, using the shared C preview curves.
  /// In pattern mode the pattern colour is generated instead of read from the bitmap.
  private func applyAdjustments(to data: UnsafeMutablePointer<UInt8>, width w: Int, height h: Int) {
    var lut = [UInt8](repeating: 0, count: 3 * 256)
    g680_swift_preview_lut(adjustments, monochrome ? 1 : 0, &lut)
    for y in 0..<h {
      for x in 0..<w {
        let offset = (y * w + x) * 4
        let rgb =
          pattern
          ? Self.patternColor(x: x, y: y, width: w, height: h)
          : (0..<3).map { Double(data[offset + $0]) / 255 }
        let gray = g680_preview_gray(g680_byte(rgb[0]), g680_byte(rgb[1]), g680_byte(rgb[2]))
        for c in 0..<3 {
          data[offset + c] = lut[c * 256 + Int(monochrome ? gray : g680_byte(rgb[c]))]
        }
        data[offset + 3] = 255
      }
    }
  }

  /// The built-in test pattern: a hue/brightness field, a grey ramp, then a fine checkerboard.
  private static func patternColor(x: Int, y: Int, width: Int, height: Int) -> [Double] {
    let u = Double(x) / Double(width - 1)
    let v = Double(y) / Double(height - 1)
    if y < 236 {
      let hue = u * 6
      let sector = floor(hue)
      let f = hue - sector
      let p = 0.10
      let q = 0.90 - 0.80 * f
      let t = 0.10 + 0.80 * f
      let palette = [
        [0.90, t, p], [q, 0.90, p], [p, 0.90, t], [p, q, 0.90], [t, p, 0.90], [0.90, p, q],
      ]
      let color = palette[Int(sector) % 6]
      return color.map { $0 * (0.40 + 0.60 * (1 - v)) }
    }
    if y < 306 {
      return [u, u, u]
    }
    let level = ((x / 6 + y / 6) & 1) != 0 ? 0.15 : 0.85
    return [level, level, level]
  }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.controlBackgroundColor.setFill()
    bounds.fill()
    guard let bitmap = previewBitmap() else {
      return
    }
    let image = NSImage(size: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
    image.addRepresentation(bitmap)
    image.draw(in: bounds.insetBy(dx: 1, dy: 1))
    NSColor.separatorColor.setStroke()
    bounds.frame(withWidth: 1)
  }
}
