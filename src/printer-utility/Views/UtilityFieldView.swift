import SwiftUI

struct UtilityFieldView: View {
  @ObservedObject var field: UtilityField
  var body: some View {
    Group {
      switch field.kind {
      case .choice:
        HStack {
          Text(field.title).frame(width: 220, alignment: .leading)
          Picker(field.title, selection: $field.value) {
            if !field.options.contains(where: { $0.value == field.value }) {
              Text("Unavailable").tag(field.value)
            }
            ForEach(field.options, id: \.value) { option in
              Text(option.label).tag(option.value)
            }
          }.labelsHidden()
        }
      case .time:
        HStack {
          Text(field.title).frame(width: 220, alignment: .leading)
          DatePicker(
            field.title,
            selection: Binding(
              get: { UtilityField.timeFormatter().date(from: field.value) ?? Date() },
              set: { field.value = UtilityField.timeFormatter().string(from: $0) }),
            displayedComponents: .hourAndMinute
          )
          .labelsHidden().environment(\.locale, Locale(identifier: "en_GB"))
          Spacer()
        }
      case .slider:
        HStack {
          Text(field.title).frame(width: 220, alignment: .leading)
          Slider(
            value: Binding(
              get: { Double(field.value) ?? 1 },
              set: { field.value = String(Int($0.rounded())) }),
            in: 1...5, step: 1
          ) { Text(field.title) }
          .labelsHidden()
          Text("Level \(field.value)").monospacedDigit().frame(width: 55)
        }
      case .toggle:
        Toggle(
          field.title,
          isOn: Binding(
            get: { field.value == "ON" },
            set: { field.value = $0 ? "ON" : "OFF" })
        )
        .toggleStyle(.checkbox)
      case .number:
        VStack(alignment: .leading, spacing: 5) {
          Text(field.title)
          TextField("Pattern number", text: $field.value).textFieldStyle(.roundedBorder)
        }
      }
    }
    .disabled(!field.enabled)
    .accessibilityLabel(field.title)
    .accessibilityIdentifier(field.id)
  }
}
