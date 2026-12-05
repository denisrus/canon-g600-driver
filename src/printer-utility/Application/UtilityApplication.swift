import AppKit

#if !G680_UTILITY_TEST
  @main
  private enum UtilityApplication {
    @MainActor static func main() {
      let app = NSApplication.shared
      let delegate = UtilityDelegate()
      applyLaunchArguments(CommandLine.arguments, to: delegate)
      if let page = delegate.previewPage, !(0...UtilityDelegate.manualPattern2PreviewPage).contains(page) {
        exit(2)
      }
      app.delegate = delegate
      withExtendedLifetime(delegate) { app.run() }
    }

    /// Reads `--preview`, `--queue NAME`, `--snapshot PATH` and `--preview-page N`. Unknown options are ignored.
    /// A snapshot or preview page implies the offline preview.
    @MainActor private static func applyLaunchArguments(_ arguments: [String], to delegate: UtilityDelegate) {
      var index = 1
      while index < arguments.count {
        let option = arguments[index]
        let value = index + 1 < arguments.count ? arguments[index + 1] : nil
        if option == "--preview" {
          delegate.preview = true
        } else if let value, applyValueOption(option, value, to: delegate) {
          index += 1
        }
        index += 1
      }
      if delegate.snapshotPath != nil || delegate.previewPage != nil {
        delegate.preview = true
      }
    }

    /// Applies an option that takes a value. Returns whether `option` was recognised.
    @MainActor private static func applyValueOption(_ option: String, _ value: String, to delegate: UtilityDelegate)
      -> Bool
    {
      switch option {
      case "--queue": delegate.pendingQueue = value
      case "--snapshot": delegate.snapshotPath = value
      case "--preview-page": delegate.previewPage = (value as NSString).integerValue
      default: return false
      }
      return true
    }
  }
#endif
