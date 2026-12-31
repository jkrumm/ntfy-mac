import Foundation

/// A stored message together with what the user and the delivery layer did with it.
public struct StoredMessage: Sendable, Hashable {
  public var message: NtfyMessage
  public var readAt: Date?
  public var ackedAt: Date?
  public var notifiedAt: Date?
  public var remindAt: Date?

  public init(
    message: NtfyMessage, readAt: Date? = nil, ackedAt: Date? = nil, notifiedAt: Date? = nil,
    remindAt: Date? = nil
  ) {
    self.message = message
    self.readAt = readAt
    self.ackedAt = ackedAt
    self.notifiedAt = notifiedAt
    self.remindAt = remindAt
  }

  public var isRead: Bool { readAt != nil }
  public var isAcknowledged: Bool { ackedAt != nil }

  /// A question somebody still waits on: not answered, not done and not expired.
  public func isOpenQuestion(at now: Date) -> Bool {
    message.isQuestion && !isAcknowledged && !message.isExpiredQuestion(at: now)
  }
}

/// Where a message stands in the newest-first order of the history: its time, then the order it was
/// stored in, which the store looks up by the key.
public struct HistoryPosition: Sendable, Hashable {
  public var time: Date
  public var topic: String
  public var id: String

  public init(time: Date, topic: String, id: String) {
    self.time = time
    self.topic = topic
    self.id = id
  }
}

/// A stored message without its text: what can change after it was stored. A list that holds the
/// message already follows it with this.
public struct HistoryMark: Sendable, Hashable {
  public var position: HistoryPosition
  public var readAt: Date?
  public var ackedAt: Date?
  public var remindAt: Date?

  public init(position: HistoryPosition, readAt: Date?, ackedAt: Date?, remindAt: Date?) {
    self.position = position
    self.readAt = readAt
    self.ackedAt = ackedAt
    self.remindAt = remindAt
  }
}

extension StoredMessage {
  public var position: HistoryPosition {
    HistoryPosition(time: message.time, topic: message.topic, id: message.id)
  }

  /// The same message with the mark's read, acknowledge and reminder state.
  public func marked(_ mark: HistoryMark) -> StoredMessage {
    var next = self
    next.readAt = mark.readAt
    next.ackedAt = mark.ackedAt
    next.remindAt = mark.remindAt
    return next
  }
}

/// Filters for browsing history. Every field narrows the result; the default matches everything.
public struct HistoryQuery: Sendable, Hashable {
  public var topic: String?
  public var unreadOnly: Bool
  /// Only messages not yet acknowledged whose priority is at least this one: the messages that
  /// still wait for an acknowledgement. nil does not look at acknowledgement.
  public var unacknowledgedFrom: Priority?
  /// Free text over title and body; each word matches as a prefix.
  public var text: String?
  public var minPriority: Priority?
  public var since: Date?
  /// Only messages at or before this time; pins a multi-page read against messages arriving.
  public var until: Date?
  public var limit: Int
  public var offset: Int
  /// Messages of these topics are left out ("All messages" without the topics that opted out).
  public var excludingTopics: Set<String>
  /// Only these messages, such as a digest's; an empty list matches nothing.
  public var only: [MessageRef]?

  public init(
    topic: String? = nil, unreadOnly: Bool = false, text: String? = nil,
    minPriority: Priority? = nil, since: Date? = nil, until: Date? = nil, limit: Int = 100,
    offset: Int = 0, unacknowledgedFrom: Priority? = nil, excludingTopics: Set<String> = [],
    only: [MessageRef]? = nil
  ) {
    self.topic = topic
    self.unreadOnly = unreadOnly
    self.unacknowledgedFrom = unacknowledgedFrom
    self.text = text
    self.minPriority = minPriority
    self.since = since
    self.until = until
    self.limit = limit
    self.offset = offset
    self.excludingTopics = excludingTopics
    self.only = only
  }
}

/// One topic as the sidebar of the History window shows it.
public struct TopicSummary: Sendable, Hashable, Identifiable {
  public let topic: String
  /// Visible messages (not withdrawn, newest of their sequence).
  public let total: Int
  public let unread: Int
  /// Time of the newest message.
  public let newest: Date

  public var id: String { topic }

  public init(topic: String, total: Int, unread: Int, newest: Date) {
    self.topic = topic
    self.total = total
    self.unread = unread
    self.newest = newest
  }
}

/// How much history is kept: the newest `maxPerTopic` rows per topic, none older than `maxAge`.
public struct RetentionPolicy: Sendable, Hashable {
  public var maxPerTopic: Int
  public var maxAge: TimeInterval

  public init(maxPerTopic: Int = 1000, maxAge: TimeInterval = 90 * 24 * 60 * 60) {
    self.maxPerTopic = maxPerTopic
    self.maxAge = maxAge
  }
}
