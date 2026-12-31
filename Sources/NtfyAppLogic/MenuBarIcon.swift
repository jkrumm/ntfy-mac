import Foundation
import NtfyCore

/// Which symbol the menu bar shows. `AppModel.menuBarIcon` takes the first that matches: alarm,
/// no connection, held notifications, something new, plain bell.
public enum MenuBarIcon: Sendable, Hashable {
  case idle, unread, paused, offline, attention

  /// An SF Symbol name.
  public var symbolName: String {
    switch self {
    case .idle: "bell"
    case .unread: "bell.badge"
    case .paused: "bell.slash"
    case .offline: "wifi.slash"
    case .attention: "exclamationmark.triangle"
    }
  }
}

/// What the bell has to say about a glance: whether something arrived since the last look, and
/// how many of those groups are open.
struct BellNews: Equatable {
  /// More open groups than this show as "9+".
  static let countCap = 9

  private(set) var exists = false
  private(set) var open = 0

  /// Counts the groups that are news since `look` (without one: the last 24 hours). A recovered
  /// outage never is.
  init(_ glance: Glance?, after look: Date?) {
    guard let glance else { return }
    let start = look ?? glance.asOf.addingTimeInterval(-Glance.recent)
    for group in glance.open + glance.older + glance.rest {
      guard group.isNews(after: start) else { continue }
      exists = true
      if group.state == .open { open += 1 }
    }
  }

  /// The number beside the bell, nil without a new open group.
  var countText: String? {
    guard open > 0 else { return nil }
    return open > Self.countCap ? "\(Self.countCap)+" : String(open)
  }
}
