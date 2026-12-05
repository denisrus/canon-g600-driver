import AppKit

/// The tool card icons: original vector artwork, preserved from the Objective-C utility.
enum UtilityIcon {
  static func image(for tool: UtilityTool) -> NSImage {
    NSImage(size: NSSize(width: 40, height: 40), flipped: false) { _ in
      NSColor(calibratedRed: 0.18, green: 0.46, blue: 0.62, alpha: 1).setStroke()
      let path = NSBezierPath()
      path.lineWidth = 1.8
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      draw(tool, into: path)
      path.stroke()
      return true
    }
  }

  private static func draw(_ tool: UtilityTool, into path: NSBezierPath) {
    switch tool {
    case .nozzleCheck: nozzlePattern(path)
    case .printHeadAlignment: crosshair(path)
    case .cleaning, .deepCleaning, .inkFlush, .inkNotifications: inkDrop(path, for: tool)
    case .bottomPlateCleaning, .rollerCleaning: roller(path, for: tool)
    case .powerOff: powerSymbol(path)
    case .autoPower: alarmClock(path)
    case .quietSettings: crescentMoon(path)
    case .customSettings: sliders(path)
    }
  }

  /// A sheet with rows of short dashes.
  private static func nozzlePattern(_ path: NSBezierPath) {
    path.appendRoundedRect(NSRect(x: 7, y: 6, width: 26, height: 29), xRadius: 3, yRadius: 3)
    for y in stride(from: 13, to: 30, by: 6) {
      for x in stride(from: 12, to: 30, by: 6) {
        path.addLine(CGFloat(x), CGFloat(y), CGFloat(x + 2), CGFloat(y))
      }
    }
  }

  /// A square target with four ticks.
  private static func crosshair(_ path: NSBezierPath) {
    path.appendRect(NSRect(x: 12, y: 12, width: 16, height: 16))
    path.addLine(20, 4, 20, 16)
    path.addLine(20, 24, 20, 36)
    path.addLine(4, 20, 16, 20)
    path.addLine(24, 20, 36, 20)
  }

  /// An ink drop, with sparkles for deep cleaning, arrows for ink flush and a plus for notifications.
  private static func inkDrop(_ path: NSBezierPath, for tool: UtilityTool) {
    path.move(to: NSPoint(x: 20, y: 34))
    path.curve(to: NSPoint(x: 10, y: 15), controlPoint1: NSPoint(x: 17, y: 29), controlPoint2: NSPoint(x: 10, y: 21))
    path.curve(to: NSPoint(x: 30, y: 15), controlPoint1: NSPoint(x: 10, y: 2), controlPoint2: NSPoint(x: 30, y: 2))
    path.curve(to: NSPoint(x: 20, y: 34), controlPoint1: NSPoint(x: 30, y: 21), controlPoint2: NSPoint(x: 23, y: 29))
    switch tool {
    case .deepCleaning:
      path.addLine(6, 31, 6, 23)
      path.addLine(2, 27, 10, 27)
      path.addLine(34, 13, 34, 5)
      path.addLine(30, 9, 38, 9)
    case .inkFlush:
      path.addLine(3, 23, 3, 11)
      path.addLine(0, 15, 3, 11)
      path.addLine(6, 15, 3, 11)
      path.addLine(37, 23, 37, 11)
      path.addLine(34, 15, 37, 11)
      path.addLine(40, 15, 37, 11)
    case .inkNotifications:
      path.addLine(17, 17, 23, 17)
      path.addLine(20, 14, 20, 20)
    default:
      break
    }
  }

  /// A roller over a sheet, with a wipe stroke for the bottom plate or a plus for the rollers.
  private static func roller(_ path: NSBezierPath, for tool: UtilityTool) {
    path.appendRoundedRect(NSRect(x: 5, y: 12, width: 30, height: 12), xRadius: 6, yRadius: 6)
    path.addLine(11, 12, 11, 24)
    path.addLine(29, 12, 29, 24)
    path.addLine(10, 30, 30, 30)
    if tool == .bottomPlateCleaning {
      path.addLine(12, 6, 28, 6)
      path.addLine(18, 3, 22, 9)
    } else {
      path.addLine(5, 33, 5, 28)
      path.addLine(2, 30, 8, 30)
    }
  }

  private static func powerSymbol(_ path: NSBezierPath) {
    path.appendArc(withCenter: NSPoint(x: 20, y: 19), radius: 13, startAngle: 55, endAngle: 125, clockwise: true)
    path.addLine(20, 35, 20, 18)
  }

  private static func alarmClock(_ path: NSBezierPath) {
    path.appendOval(in: NSRect(x: 7, y: 7, width: 26, height: 26))
    path.addLine(20, 28, 20, 19)
    path.addLine(20, 19, 27, 15)
    path.addLine(4, 33, 9, 36)
    path.addLine(31, 36, 36, 33)
  }

  private static func crescentMoon(_ path: NSBezierPath) {
    path.move(to: NSPoint(x: 28, y: 33))
    path.curve(to: NSPoint(x: 28, y: 7), controlPoint1: NSPoint(x: 1, y: 36), controlPoint2: NSPoint(x: 1, y: 4))
    path.curve(to: NSPoint(x: 28, y: 33), controlPoint1: NSPoint(x: 16, y: 13), controlPoint2: NSPoint(x: 16, y: 27))
    path.addLine(31, 31, 37, 31)
    path.addLine(34, 28, 34, 34)
  }

  /// Three slider tracks with knobs.
  private static func sliders(_ path: NSBezierPath) {
    for y in stride(from: 10, to: 35, by: 10) {
      path.addLine(5, CGFloat(y), 35, CGFloat(y))
      path.appendOval(in: NSRect(x: y == 20 ? 23 : 11, y: y - 3, width: 6, height: 6))
    }
  }
}

extension NSBezierPath {
  /// Adds a separate straight segment from (x1, y1) to (x2, y2).
  fileprivate func addLine(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
    move(to: NSPoint(x: x1, y: y1))
    line(to: NSPoint(x: x2, y: y2))
  }
}
