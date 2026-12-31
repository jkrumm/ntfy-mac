import Foundation

/// Where the stream connection stands. Published by the supervisor, driven by `ReconnectMachine`.
public enum ConnectionStatus: Sendable, Hashable {
  /// Not started, or stopped.
  case stopped
  case connecting
  case connected
  /// Waiting to retry; `attempt` counts consecutive failures (0 after a clean close).
  case backingOff(until: Date, attempt: Int)
  /// Nothing to subscribe to yet; the topics are asked for again at `until`.
  case noTopics(until: Date)
  /// No network path; nothing is attempted until it returns.
  case offline
  /// The Mac is going to sleep; nothing runs until it wakes.
  case paused
  /// A failure retrying cannot fix. Stays until an explicit restart.
  case halted(NtfyError)
}

extension ConnectionStatus {
  /// The case without its payload, for log lines.
  var traceName: String {
    switch self {
    case .stopped: "stopped"
    case .connecting: "connecting"
    case .connected: "connected"
    case .backingOff: "backingOff"
    case .noTopics: "noTopics"
    case .offline: "offline"
    case .paused: "paused"
    case .halted: "halted"
    }
  }
}
