import Foundation
import NtfyCore

/// What the sidebar picks and the filter bar above the list shows and does.
extension HistoryModel {
  /// The views the sidebar offers: what is still open, everything, or one topic.
  public enum Scope: Sendable, Hashable {
    case all
    case open
    case topic(String)
  }

  public var scope: Scope {
    if openOnly { return .open }
    return selectedTopic.map(Scope.topic) ?? .all
  }

  /// Moves to a view of the sidebar; the search and the filters stay.
  public func show(_ scope: Scope) {
    switch scope {
    case .all:
      openOnly = false
      selectedTopic = nil
    case .open:
      selectedTopic = nil
      openOnly = true
    case .topic(let topic):
      openOnly = false
      selectedTopic = topic
    }
  }

  /// The name of the view above the list.
  public var scopeTitle: String {
    switch scope {
    case .all: "All messages"
    case .open: "Open"
    case .topic(let topic): topic
    }
  }

  /// Search, priority, date or unread narrows the list (the selected topic does not).
  public var isNarrowing: Bool {
    !trimmedSearch.isEmpty || minPriority != nil || dateFilter != .all || unreadOnly
  }

  /// Drops search and the filters but stays in the topic or the Open view.
  public func clearNarrowing() {
    let kept = scope
    resetFilters()
    show(kept)
  }

  /// The Acknowledge action belongs on this row: its priority needs one and it has none yet.
  public func canAcknowledge(_ row: MessageRow) -> Bool {
    acknowledgePolicy.isPending(priority: row.priority, isAcknowledged: row.isAcknowledged)
  }
}
