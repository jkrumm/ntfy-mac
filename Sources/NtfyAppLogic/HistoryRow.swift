import Foundation
import NtfyCore

/// One row of the History log: the messages of one `MessageGroup`. It is known by its newest one.
public struct HistoryRow: Sendable, Hashable, Identifiable {
  /// Newest first, never empty.
  public let messages: [MessageRow]
  public let newest: MessageRow
  /// The monitor of an outage, else the newest message's title.
  public let title: String
  /// How often it happened; for an outage, how often the monitor went down.
  public let count: Int
  /// The highest one.
  public let priority: Priority
  /// Something in it waits for the user.
  public let isOpen: Bool
  /// An outage that still lasts, since when. nil while the list is narrowed, which may hide the Up.
  public let downSince: Date?
  /// An outage that ended, after how long.
  public let recoveredAfter: TimeInterval?

  public var key: MessageKey { newest.key }
  public var id: String { newest.id }
  public var topic: String { newest.topic }
  public var time: Date { newest.time }
  public var isRead: Bool { messages.allSatisfy(\.isRead) }
  public var isAcknowledged: Bool { messages.allSatisfy(\.isAcknowledged) }
  /// High or urgent: worth a marker.
  public var isUrgent: Bool { priority >= .high }

  public func holds(_ key: MessageKey) -> Bool { messages.contains { $0.key == key } }

  /// "recovered, 11 min" or "down for 24 min"; nil for what is no outage.
  public func outageText(now: Date) -> String? {
    if let recoveredAfter { return "recovered, \(Self.span(recoveredAfter))" }
    return downSince.map { "down for \(Self.span(now.timeIntervalSince($0)))" }
  }

  /// The groups of these messages, newest first.
  public static func rows(
    of messages: [StoredMessage], calendar: Calendar, narrowed: Bool
  ) -> [HistoryRow] {
    MessageGroup.log(messages, calendar: calendar).compactMap {
      HistoryRow($0, narrowed: narrowed)
    }
  }

  private init?(_ group: MessageGroup, narrowed: Bool) {
    let rows = group.messages.map(MessageRow.init)
    guard let newest = rows.first else { return nil }
    messages = rows
    self.newest = newest
    title = group.isOutage ? group.title : newest.title
    count = group.count
    priority = group.priority
    isOpen = group.state == .open
    downSince = narrowed ? nil : group.downSince
    recoveredAfter = group.state == .recovered ? group.outageLength : nil
  }

  private static func span(_ seconds: TimeInterval) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 1 { return "under 1 min" }
    if minutes < 60 { return "\(minutes) min" }
    let (hours, rest) = (minutes / 60, minutes % 60)
    if hours < 24 { return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min" }
    return hours % 24 == 0 ? "\(hours / 24) d" : "\(hours / 24) d \(hours % 24) h"
  }
}
