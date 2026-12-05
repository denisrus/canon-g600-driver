import Foundation

struct SettingsFailure: LocalizedError {
  let message: String
  var detail = ""
  var errorDescription: String? { message }
}
func reject(_ message: String) throws -> Never { throw SettingsFailure(message: message) }
