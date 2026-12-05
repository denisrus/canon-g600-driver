import AppKit

extension UtilityDelegate {
  static let manualPattern1PreviewPage = UtilityTool.allCases.count
  static let manualPattern2PreviewPage = UtilityTool.allCases.count + 1

  func presentPreviewIfRequested() {
    if let page = previewPage {
      // Pages 0–11 are the tool cards; the two manual-alignment pattern sheets follow.
      if page < UtilityTool.allCases.count {
        openCard(page)
      } else {
        self.page = String(UtilityTool.printHeadAlignment.rawValue)
        showManualValues(page == Self.manualPattern1PreviewPage ? 1 : 3)
      }
    }
      
    if let path = snapshotPath {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        do {
          try self.writeSnapshot(path)
          exit(0)
        } catch { exit(1) }
      }
    }
  }

  func writeSnapshot(_ path: String) throws {
    let target = sheet?.contentView ?? window.contentView!
    target.layoutSubtreeIfNeeded()
    target.display()
    guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else {
      throw NSError(domain: "org.g680native.utility", code: 1)
    }
    target.cacheDisplay(in: target.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: path), options: .atomic)
  }

  func loadPreviewSettings() {
    capability = [
      "model": "G600 series", "firmver": "4.021", "drylevel": "1,2,3,4,5",
      "papergap": "auto,wide", "autopoweron": "ON,OFF", "autopoweroff.mode": "ON,OFF",
      "autopoweroff.time": "15,30,60,120,240", "silentmode.mode": "ON,OFF,time",
      "silentmode.starttime": "", "silentmode.endtime": "", "ink_detect": "ON,OFF",
    ]
    current = [
      "drylevel": "3", "papergap": "auto", "autopoweron": "OFF", "autopoweroff.mode": "OFF",
      "autopoweroff.time": "240", "silentmode.mode": "ON", "silentmode.starttime": "2100",
      "silentmode.endtime": "0700", "ink_detect": "ON",
    ]
    for (n, sign) in "ABCDEFGHIJKLMNOPQRSTUVWXYZa".enumerated() {
      let key = "setregistration.\(n<16 ? "1" : "2").\(sign)"
      capability[key] = n < 16 ? "-5:5" : "QVa".contains(sign) ? "-4:4" : "-2:2"
      current[key] = "0"
    }
    baselineMismatch = "None"
    model = "G600 series · 4.021"
    registered = "Registered in rear tray: Plain Paper · A4"
    status = "Offline preview. No printer communication or queue changes."
    setBusy(false)
  }

}
