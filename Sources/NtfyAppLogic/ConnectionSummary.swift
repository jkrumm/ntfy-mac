import Foundation
import NtfyCore

/// The connection as the UI shows it: a small closed set instead of the supervisor's machine
/// states. A pause the user chose is not part of it; it is `AppModel.pausedUntil`, because
/// notifications are held while the stream stays connected.
public enum ConnectionSummary: Sendable, Hashable {
  /// The local pipeline runs: `notify` works, nothing is streamed.
  case notConfigured
  /// Not started yet, starting, or waiting for a pipeline.
  case connecting
  case connected
  /// Waiting to retry after a failure; `attempt` counts consecutive failures.
  case retrying(until: Date, attempt: Int)
  /// The server is set up, but there is no topic to read.
  case noTopics
  /// No network path.
  case offline
  /// The Mac is going to sleep.
  case sleeping
  /// Retrying cannot fix it: the user has to act (credentials, server address).
  case needsAttention(reason: String)
  /// Nothing runs, because the history cannot be opened; the app keeps trying.
  case historyUnavailable(reason: String)

  public init(_ status: ConnectionStatus) {
    switch status {
    case .stopped, .connecting: self = .connecting
    case .connected: self = .connected
    case .backingOff(let until, let attempt): self = .retrying(until: until, attempt: attempt)
    case .noTopics: self = .noTopics
    case .offline: self = .offline
    case .paused: self = .sleeping
    case .halted(let error): self = .needsAttention(reason: Self.reason(for: error))
    }
  }

  public init(historyFailure error: NtfyError) {
    self = .historyUnavailable(reason: Self.reason(forHistory: error))
  }

  /// One line for the status row.
  public var title: String {
    switch self {
    case .notConfigured: "No server configured"
    case .connecting: "Connecting"
    case .connected: "Connected"
    case .retrying: "Reconnecting"
    case .offline: "Offline"
    case .noTopics: "Add a topic in Settings"
    case .sleeping: "Sleeping"
    case .needsAttention(let reason): reason
    case .historyUnavailable: "Not receiving: the history cannot be opened"
    }
  }

  /// The state calls for a visit to Settings.
  public var needsSettings: Bool {
    switch self {
    case .notConfigured, .needsAttention, .noTopics: true
    case .connecting, .connected, .retrying, .offline, .sleeping, .historyUnavailable: false
    }
  }

  /// The user has to know, whatever else the menu bar would show.
  public var isAlarming: Bool {
    switch self {
    case .needsAttention, .historyUnavailable: true
    case .notConfigured, .connecting, .connected, .retrying, .offline, .sleeping, .noTopics: false
    }
  }

  /// A new connection attempt can help.
  public var canReconnect: Bool {
    switch self {
    case .retrying, .offline: true
    case .notConfigured, .connecting, .connected, .sleeping, .needsAttention, .historyUnavailable,
      .noTopics:
      false
    }
  }

  /// Why nothing arrives while the saved token is for another server than `server`.
  static func reason(tokenFor server: String) -> String {
    "Enter the access token for \(server)"
  }

  /// The storage error in its own words, which name the cause (disk full, no access, damaged).
  static func reason(forHistory error: NtfyError) -> String {
    guard case .storage(let detail) = error else { return "The history cannot be opened" }
    return "The history cannot be opened (\(detail))"
  }

  static func reason(for error: NtfyError) -> String {
    switch error {
    // Also a topic that needs a sign-in, without a token or with one that may not read it.
    case .unauthorized: "Access refused: check sign-in and topics"
    case .redirected: "The server address redirects; check the URL"
    case .insecureServer: "A token needs an https server"
    case .invalidTopic: "A topic name is not accepted by the server"
    case .permissionDenied: "Permission denied"
    case .noTopics: "Add a topic in Settings"
    case .serverUnreachable, .rateLimited, .appUnavailable, .appTimedOut, .invalidResponse,
      .storage:
      "The connection stopped"
    }
  }
}
