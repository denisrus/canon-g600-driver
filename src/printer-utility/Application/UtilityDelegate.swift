import AppKit
import Combine
import SwiftUI

/// Coordinates application state and the native window lifecycle.
///
/// The extensions in `Workflows/` implement each tool page; `UtilityDelegate+Launch.swift` and
/// `UtilityDelegate+Preview.swift` handle launch arguments and the offline preview.
@MainActor
final class UtilityDelegate: NSObject, ObservableObject, NSApplicationDelegate, NSWindowDelegate {
  static let mainContentSize = NSSize(width: 780, height: 560)
  enum PrimaryAction { case apply, run, resetInk, alignment, manualAlignment }

  var window: NSWindow!
  var sheet: NSWindow?

  // MARK: Printer state
  @Published var queues: [PrinterQueue] = []
  @Published var selectedQueue = 0
  var selectedQueueName: String?
  @Published var status = ""
  @Published var model = ""
  @Published var registered = ""
  @Published var current: [String: String] = [:]
  @Published var capability: [String: String] = [:]
  @Published var maintenance: [String: String] = [:]
  var baselineMismatch = "None"

  // MARK: Tool page state
  @Published var controls: [String: UtilityField] = [:]
  @Published var fieldOrder: [String] = []
  @Published var sheetTitle = ""
  @Published var sheetStatus = ""
  @Published var instructions = ""
  /// The open tool's card index as text; see `currentTool`.
  @Published var page = ""
  @Published var applyTitle = ""
  @Published var applyEnabled = true
  /// Progress through a multi-step tool such as manual alignment or roller cleaning.
  @Published var manualStage = 0
  @Published var busy = false
  var primaryAction = PrimaryAction.apply

  // MARK: Launch options
  var pendingQueue: String?
  var snapshotPath: String?
  var previewPage: Int?
  var preview = false

  // MARK: Device access, replaceable by tests
  var discoverQueues: @Sendable () -> [PrinterQueue] = { PrinterQueueStore.queues() }
  var deviceAction: @Sendable (String, String) throws -> Void = { host, action in
    try G680DeviceSettings(host: host).perform(action)
  }
  var deviceApply: @Sendable (String, [String: String]) throws -> Void = { host, fields in
    try G680DeviceSettings(host: host).apply(fields)
  }

  /// The tool whose page is open, if any.
  var currentTool: UtilityTool? { Int(page).flatMap(UtilityTool.init(rawValue:)) }

  var printer: PrinterQueue? {
    queues.indices.contains(selectedQueue) ? queues[selectedQueue] : nil
  }

  var quietTimesVisible: Bool { controls["silentmode.mode"]?.value == "time" }

  /// Whether the selected queue's user prefers manual print head alignment.
  var prefersManualAlignment: Bool {
    UserDefaults.standard.bool(forKey: Self.manualAlignmentKey(printer?.name ?? ""))
  }

  static func manualAlignmentKey(_ queueName: String) -> String { "manualAlignment." + queueName }

  // MARK: - Application lifecycle

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    installMainMenu()
    window = makeMainWindow()
    queues =
      preview
      ? [PrinterQueue(name: "Preview", title: "G600 series · Offline preview", host: "", isNative: true)]
      : []
    if let index = queues.firstIndex(where: { $0.name == pendingQueue }) {
      selectedQueue = index
    }
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    refresh(nil)
    presentPreviewIfRequested()
  }

  private func installMainMenu() {
    let menu = NSMenu()
    let appItem = NSMenuItem()
    menu.addItem(appItem)
    appItem.submenu = NSMenu()
    appItem.submenu!.addItem(
      withTitle: "Quit G600 Series Printer Utility",
      action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    NSApp.mainMenu = menu
  }

  private func makeMainWindow() -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: Self.mainContentSize),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "G600 Series Printer Utility"
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: UtilityMainView(utility: self))
    return window
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if busy {
      status = "Wait for the current printer request to finish before quitting."
      return .terminateCancel
    }
    if let sheet {
      window.endSheet(sheet)
    }
    return .terminateNow
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool { !busy }

  // MARK: - Busy state and background work

  func setBusy(_ value: Bool, resumePendingSelection: Bool = true) {
    let finished = busy && !value
    busy = value
    if finished && resumePendingSelection && pendingQueue != nil {
      DispatchQueue.main.async { self.applyPendingLaunchSelection() }
    }
  }

  /// Runs blocking printer I/O off the main thread, then delivers its outcome on the main actor.
  /// CUPS enumeration, Bonjour resolution and USB discovery can all wait on disconnected devices.
  func runInBackground<Value: Sendable>(
    _ work: @escaping @Sendable () throws -> Value,
    completion: @escaping @MainActor @Sendable (Result<Value, Error>) -> Void
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { try work() }
      DispatchQueue.main.async { completion(result) }
    }
  }

  // MARK: - Printer selection

  /// Forgets everything read from the previously selected printer.
  func clearPrinterState() {
    current = [:]
    capability = [:]
    maintenance = [:]
    model = ""
    registered = ""
  }

  func cardSupported(_ index: Int) -> Bool {
    let tool = UtilityTool(rawValue: index)
    if tool == .inkNotifications {
      return capability["ink_detect"] != nil
    }
    guard let required = tool?.requiredCapability else {
      return true
    }
    return preview || maintenance[required] != nil
  }

  func cardEnabled(_ index: Int) -> Bool { !busy && !current.isEmpty && cardSupported(index) }

  func selectQueue(_ index: Int) {
    guard !busy, sheet == nil, queues.indices.contains(index) else {
      return
    }
    pendingQueue = nil
    selectedQueue = index
    selectedQueueName = printer?.name
    clearPrinterState()
    refresh(nil)
  }
}
