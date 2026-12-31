import NtfyCore

/// A model that runs a sender's action and says in its notice how that went. History and the menu
/// bar panel report it alike.
@MainActor
protocol SenderActionReporting: AnyObject {
  var actionFailure: String? { get set }
  var log: @Sendable (String) -> Void { get }
  func noteFailure(_ what: String, _ error: NtfyError)
}

extension SenderActionReporting {
  /// A declined or ignored press leaves the notice as it is.
  func report(_ outcome: ResponseOutcome, of what: String) {
    switch outcome {
    case .completed: actionFailure = nil
    case .failed(let error): noteFailure(what, error)
    case .denied(let why):
      log("\(what): \(why)")
      actionFailure = "\(what): \(why)"
    case .declined, .ignored: break
    }
  }
}

/// The line a model shows when a click was not saved.
enum ActionFailure {
  /// What an action meets while no pipeline runs.
  static let noHistory = NtfyError.storage("the history is not open")

  /// What fails when the sender's button `label` does.
  static func action(_ label: String) -> String { "\u{201C}\(label)\u{201D} failed" }

  /// "Not deleted: disk full".
  static func text(_ what: String, _ error: NtfyError) -> String {
    let reason = if case .storage(let text) = error { text } else { "\(error)" }
    return "\(what): \(reason)"
  }
}
