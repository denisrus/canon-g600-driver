import SwiftUI

/// The sheet that shows one tool's instructions, fields, status and buttons.
struct UtilityPageView: View {
  @ObservedObject var utility: UtilityDelegate

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(utility.sheetTitle).font(.system(size: 20, weight: .semibold))
      if !utility.instructions.isEmpty {
        Text(utility.instructions).fixedSize(horizontal: false, vertical: true)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          fields
        }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
      }.disabled(utility.busy)
      statusRow
      buttonRow
    }.padding(24).frame(width: 620).frame(maxHeight: .infinity)
      .background(Color(nsColor: .windowBackgroundColor))
  }

  @ViewBuilder private var fields: some View {
    if utility.fieldOrder.contains(where: { $0.hasPrefix("setregistration.") }) {
      alignmentValueGrid
    } else if utility.currentTool == .quietSettings, let mode = utility.controls["silentmode.mode"],
      let start = utility.controls["silentmode.starttime"],
      let end = utility.controls["silentmode.endtime"]
    {
      UtilityQuietFields(mode: mode, start: start, end: end)
    } else {
      ForEach(utility.fieldOrder, id: \.self) { key in
        if let field = utility.controls[key] {
          UtilityFieldView(field: field)
        }
        explanation(after: key)
      }
      if utility.currentTool == .printHeadAlignment {
        Button("Print Current Alignment Values") { utility.printAlignmentValues(nil) }
      }
    }
  }

  /// Manual alignment pattern values, four letters per row.
  private var alignmentValueGrid: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
      ForEach(utility.fieldOrder, id: \.self) { key in
        if let field = utility.controls[key] {
          UtilityFieldView(field: field)
        }
      }
    }
  }

  /// Help and extra controls shown below particular fields.
  @ViewBuilder private func explanation(after key: String) -> some View {
    if key == "drylevel" {
      Text("Short → Long. Increase the wait if the next sheet smudges wet ink.")
        .font(.callout).foregroundColor(.secondary)
    }
    if key == "ink_detect" {
      HStack {
        Spacer()
        Button("Set Notification") { utility.applyPage(nil) }
      }
      Text(
        "Reset only after refilling the selected ink (or every tank for All colors) to its upper line. This changes the estimate; it does not add ink. Before enabling alerts, refill all six tanks to the upper line and reset all counters."
      )
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var statusRow: some View {
    HStack(alignment: .top) {
      if utility.busy {
        ProgressView().controlSize(.small)
      }
      Text(utility.sheetStatus).font(.caption).foregroundColor(.secondary)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
        .accessibilityIdentifier("pageStatus")
    }
  }

  private var buttonRow: some View {
    HStack {
      Button("Close") { utility.closePage(nil) }.keyboardShortcut(.cancelAction)
      Spacer()
      Button(utility.applyTitle) { utility.performPrimaryAction() }
        .disabled(!utility.applyEnabled)
    }.disabled(utility.busy)
  }
}
