import NtfyCore
import Observation

/// What the menu bar panel says about updates. The updater drives `state`; the panel calls `check`.
@MainActor @Observable
public final class UpdateMenuModel {
  public enum State: Equatable, Sendable {
    /// Nothing: a development build has nothing to offer.
    case hidden
    /// No check, only the reason.
    case blocked(String)
    case ready
    /// A scheduled check found this version and left the decision to the user.
    case available(String)
  }

  public private(set) var state: State
  /// What a check does; the updater sets it.
  @ObservationIgnored public var onCheck: @MainActor () -> Void

  public init(state: State = .hidden, onCheck: @escaping @MainActor () -> Void = {}) {
    self.state = state
    self.onCheck = onCheck
  }

  /// The row for an updater that cannot run.
  public static func state(
    for reason: UpdateUnavailableReason, pinFailed: Bool = false
  ) -> State {
    switch reason {
    case .unsigned: .hidden
    case .disabled:
      .blocked(
        pinFailed
          ? "Updates are off: the recorded team could not be read or saved"
          : "Updates are turned off (NTFY_MAC_NO_SELF_UPDATE)")
    case .teamMismatch: .blocked("Updates are off: this build is signed by another team")
    }
  }

  /// The panel offers a check.
  public var canCheck: Bool {
    switch state {
    case .ready, .available: true
    case .hidden, .blocked: false
    }
  }

  public func set(_ state: State) { self.state = state }

  public func check() { onCheck() }
}
