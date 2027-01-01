import Foundation
import NtfyCore

/// What the sidebar picks and the filter button and the line above the list show and do.
extension HistoryModel {
  /// What the user narrowed the list to. A change starts again at the first page.
  struct Filters: Equatable {
    var topic: String?
    var text: String
    var minPriority: Priority?
    var date: HistoryDateFilter
    var unreadOnly: Bool
    var openOnly: Bool
    var digest: [MessageRef]?
  }

  var filters: Filters {
    Filters(
      topic: selectedTopic, text: trimmedSearch, minPriority: minPriority, date: dateFilter,
      unreadOnly: unreadOnly, openOnly: openOnly, digest: digest)
  }

  /// The History window opened: it starts at what is still open, without the search, the filters
  /// and the selection of before. What the window was asked to show is applied after this.
  public func opened() {
    resetFilters()
    show(.open)
    clearSelection()
  }

  /// The window was asked to show a digest's messages: All messages without search or filters,
  /// only those, and nothing selected.
  public func apply(digest messages: [MessageRef]) async {
    resetFilters()
    digest = messages
    await select(nil)
    await refresh()
  }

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
    digest = nil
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

  /// "1 message", "12 messages": what the view lists, loaded or not.
  public var resultCountTitle: String {
    resultCount == 1 ? "1 message" : "\(resultCount) messages"
  }

  /// What the filters narrow the list to and how much is left, such as
  /// "Unread, priority 4 and up: 12 messages"; nil with no filter on. The search is not named:
  /// its field shows it.
  public var filterSummary: String? {
    var parts: [String] = []
    if unreadOnly { parts.append("unread") }
    if let level = minPriority {
      parts.append(level == .max ? "urgent only" : "priority \(level.rawValue) and up")
    }
    if dateFilter != .all { parts.append(dateFilter.title.lowercased()) }
    guard !parts.isEmpty else { return nil }
    let filters = parts.joined(separator: ", ")
    return filters.prefix(1).uppercased() + filters.dropFirst() + ": " + resultCountTitle
  }

  /// Drops search and the filters but stays in the topic or the Open view.
  public func clearNarrowing() {
    let kept = scope
    resetFilters()
    show(kept)
  }

  /// The Acknowledge action belongs on this row: its priority needs one and it has none yet.
  public func canAcknowledge(_ row: MessageRow) -> Bool {
    acknowledgePolicy.isPending(
      priority: row.priority, isAcknowledged: row.isAcknowledged, isQuestion: row.isQuestion)
  }
}
