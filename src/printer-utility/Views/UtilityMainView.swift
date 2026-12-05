import SwiftUI

/// The main window: printer picker, tool cards, and the printer's media and status lines.
struct UtilityMainView: View {
  @ObservedObject var utility: UtilityDelegate

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      header
      printerPicker
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
        ForEach(UtilityCard.all) { card in
          UtilityCardButton(card: card, utility: utility)
        }
      }
      actionRow
      Text(utility.registered).font(.callout).frame(minHeight: 22, alignment: .topLeading)
      Text(utility.status).font(.caption).foregroundColor(.secondary)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
        .accessibilityIdentifier("utilityStatus")
      Spacer(minLength: 0)
    }.padding(22).frame(
      width: UtilityDelegate.mainContentSize.width, height: UtilityDelegate.mainContentSize.height
    )
    .background(Color(nsColor: .windowBackgroundColor))
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text("Printer Utility").font(.system(size: 28, weight: .semibold))
      Text("Maintenance, paper handling and everyday settings").foregroundColor(.secondary)
    }
  }

  private var printerPicker: some View {
    HStack {
      Picker(
        "Printer",
        selection: Binding(
          get: { utility.selectedQueue },
          set: { utility.selectQueue($0) })
      ) {
        ForEach(utility.queues.indices, id: \.self) { index in
          Text(utility.queues[index].title).tag(index)
        }
      }.labelsHidden().accessibilityLabel("Printer")
        .disabled(utility.busy || utility.queues.isEmpty)
      Text(utility.model).font(.caption).foregroundColor(.secondary)
    }
  }

  private var actionRow: some View {
    HStack {
      Button("Update Media Information") { utility.updateMedia(nil) }
        .disabled(utility.queues.isEmpty)
      Spacer()
      if utility.busy {
        ProgressView().controlSize(.small)
      }
      Button("Refresh") { utility.refresh(nil) }
    }.disabled(utility.busy)
  }
}

/// One tool card. Unsupported tools stay visible but disabled, with an explanation as help.
private struct UtilityCardButton: View {
  let card: UtilityCard
  @ObservedObject var utility: UtilityDelegate

  var body: some View {
    Button {
      utility.openCard(card.id)
    } label: {
      HStack(spacing: 10) {
        icon.resizable().frame(width: 36, height: 36)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(card.title).font(.system(size: 13, weight: .medium))
          Text(card.subtitle).font(.system(size: 11)).foregroundColor(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.padding(10).frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
    .disabled(!utility.cardEnabled(card.id))
    .help(
      utility.cardSupported(card.id)
        ? card.subtitle
        : "This action was not advertised by the printer. Refresh to try reading its capabilities again."
    )
    .accessibilityLabel(card.title)
  }

  private var icon: Image {
    guard let tool = UtilityTool(rawValue: card.id) else {
      return Image(nsImage: NSImage())
    }
    return Image(nsImage: UtilityIcon.image(for: tool))
  }
}
