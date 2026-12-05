import AppKit

/// Original vector artwork for the borderless extension slider: the paper outline stays fixed
/// while the photo extends farther beyond it at Max. Drawn at the display's native scale.
enum BorderlessIllustration {
  static func image(size: NSSize, maximum: Bool) -> NSImage {
    NSImage(size: size, flipped: true) { bounds in
      let paper = bounds.insetBy(dx: 4.5, dy: 4.5)
      let photo = maximum ? paper.insetBy(dx: -3, dy: -3) : paper
      if maximum {
        // The faded part of the photo that extends past the paper edges.
        clipped(to: photo) { drawPhoto(in: photo, maximum: maximum, alpha: 0.35) }
      }
      NSColor.controlBackgroundColor.setFill()
      NSBezierPath(rect: paper).fill()
      clipped(to: paper) { drawPhoto(in: photo, maximum: maximum, alpha: 1) }
      strokePaper(paper)
      if maximum {
        strokeExtension(photo)
      }
      return true
    }
  }

  private static func clipped(to rect: NSRect, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: rect).addClip()
    draw()
    NSGraphicsContext.restoreGraphicsState()
  }

  /// A tinted photo area with a simple figure, scaled up when the photo is extended.
  private static func drawPhoto(in photo: NSRect, maximum: Bool, alpha: CGFloat) {
    NSColor.systemBlue.withAlphaComponent(0.22 * alpha).setFill()
    NSBezierPath(rect: photo).fill()
    let scale: CGFloat = maximum ? 1.3 : 1
    let centerX = photo.midX
    NSColor.systemBlue.withAlphaComponent(alpha).setFill()
    let head = NSRect(x: centerX - 3 * scale, y: photo.minY + 4 * scale, width: 6 * scale, height: 6 * scale)
    NSBezierPath(ovalIn: head).fill()
    let body = NSRect(x: centerX - 5 * scale, y: photo.minY + 10 * scale, width: 10 * scale, height: 15 * scale)
    NSBezierPath(roundedRect: body, xRadius: 3 * scale, yRadius: 3 * scale).fill()
  }

  private static func strokePaper(_ paper: NSRect) {
    NSColor.labelColor.withAlphaComponent(0.65).setStroke()
    let outline = NSBezierPath(rect: paper)
    outline.lineWidth = 1
    outline.stroke()
  }

  private static func strokeExtension(_ photo: NSRect) {
    NSColor.secondaryLabelColor.withAlphaComponent(0.6).setStroke()
    let outline = NSBezierPath(rect: photo)
    outline.lineWidth = 0.5
    outline.setLineDash([2, 1], count: 2, phase: 0)
    outline.stroke()
  }
}
