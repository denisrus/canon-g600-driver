import SwiftUI

struct UtilityQuietFields: View {
  @ObservedObject var mode: UtilityField
  let start: UtilityField
  let end: UtilityField
  var body: some View {
    UtilityFieldView(field: mode)
    if mode.value == "time" {
      UtilityFieldView(field: start)
      UtilityFieldView(field: end)
    }
  }
}
