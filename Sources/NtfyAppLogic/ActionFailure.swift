import NtfyCore

/// The line a model shows when a click was not saved.
enum ActionFailure {
  /// What an action meets while no pipeline runs.
  static let noHistory = NtfyError.storage("the history is not open")

  /// "Not deleted: disk full".
  static func text(_ what: String, _ error: NtfyError) -> String {
    let reason = if case .storage(let text) = error { text } else { "\(error)" }
    return "\(what): \(reason)"
  }
}
