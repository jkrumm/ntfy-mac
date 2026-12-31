import Foundation

/// Messages that say the same thing: one monitor's outage, or repeats of one text.
public struct MessageGroup: Sendable, Hashable {
  public enum State: String, Sendable, Hashable {
    /// Waits for the user: an outage that lasts, or an urgent message that is not done.
    case open
    /// An outage that ended.
    case recovered
    case rest
  }

  public let key: String
  public let topic: String
  /// The monitor of an outage, else the message title, else the topic.
  public let title: String
  /// The first line of the newest message's body.
  public let line: String
  /// How often it happened; for an outage, how often the monitor went down. A group that holds
  /// only Ups counts those.
  public let count: Int
  /// The highest one.
  public let priority: Priority
  public let first: Date
  public let last: Date
  /// Newest first, never empty.
  public let messages: [StoredMessage]
  /// The newest message's.
  public let actions: [MessageAction]
  public let state: State
}

extension MessageGroup {
  /// The one rule for "new", for the verdict and the menu bar: priority 3 or more, with an unread
  /// message newer than `date`.
  public func isNews(after date: Date = .distantPast) -> Bool {
    priority >= .default && messages.contains { !$0.isRead && $0.message.time > date }
  }
}

/// What the history says at a moment: what is open, what recovered and what else arrived.
public struct Glance: Sendable, Hashable {
  public let asOf: Date
  public let since: Date
  /// Open groups with a message in the last 24 hours, outages first.
  public let open: [MessageGroup]
  /// Open groups whose newest message is older than that.
  public let older: [MessageGroup]
  /// Outages that ended after `since`.
  public let recovered: [MessageGroup]
  /// Everything else that arrived after `since`.
  public let rest: [MessageGroup]
  /// A stretch in which nothing could arrive, when the caller knows of one.
  public let gap: DateInterval?

  /// Groups of the rest with priority 3 or more and something unread.
  public var newCount: Int {
    rest.filter { $0.isNews() }.count
  }

  public var verdict: String {
    if !open.isEmpty { return "\(open.count) open" }
    return newCount > 0 ? "Nothing needs you, \(newCount) new" : "Nothing needs you"
  }
}

extension Glance {
  /// What counts as recent: the open groups shown, and how far back a first look reaches.
  public static let recent: TimeInterval = 24 * 60 * 60
  private static let lookback: TimeInterval = 7 * recent
  private static let pageSize = 1000

  /// `messages` are newest first, as the history returns them: ntfy counts whole seconds, so the
  /// order decides between two messages of the same second.
  public static func make(
    _ messages: [StoredMessage], config: Config, since: Date, now: Date, gap: DateInterval? = nil
  ) -> Glance {
    var open: [MessageGroup] = []
    var older: [MessageGroup] = []
    var recovered: [MessageGroup] = []
    var rest: [MessageGroup] = []
    let recentStart = now.addingTimeInterval(-recent)
    let shown = messages.filter { !config.suppresses($0.message) }
    for (key, all) in MessageGroup.byKey(shown) {
      switch state(of: all, since: since) {
      case .open:
        guard let group = MessageGroup(key: key, all, state: .open) else { continue }
        if group.last >= recentStart { open.append(group) } else { older.append(group) }
      case .recovered:
        MessageGroup(key: key, all, state: .recovered).map { recovered.append($0) }
      case .rest:
        let arrived = all.filter { $0.message.time >= since }
        MessageGroup(key: key, arrived, state: .rest).map { rest.append($0) }
      }
    }
    return Glance(
      asOf: now, since: since, open: outagesFirst(open), older: outagesFirst(older),
      recovered: recovered, rest: rest, gap: gap)
  }

  /// Reads as far back as an answer needs: `since`, a week for the outages, and the oldest urgent
  /// message that still waits.
  public static func load(
    _ inbox: any HistoryInbox, config: Config, since: Date, now: Date, gap: DateInterval? = nil
  ) async throws(NtfyError) -> Glance {
    let oldestWaiting = try await inbox.unacknowledged(minPriority: .high)
      .first { !config.suppresses($0.message) }?.message.time
    let start = min(since, now.addingTimeInterval(-lookback), oldestWaiting ?? now)
    let messages = try await read(inbox, from: start, until: now)
    return make(messages, config: config, since: since, now: now, gap: gap)
  }

  /// How many open groups there are in the last 24 hours, from the messages of those hours alone.
  public static func recentOpenCount(
    _ inbox: any HistoryInbox, config: Config, now: Date
  ) async throws(NtfyError) -> Int {
    let start = now.addingTimeInterval(-recent)
    let messages = try await read(inbox, from: start, until: now)
    return make(messages, config: config, since: start, now: now).open.count
  }

  /// Every stored message from `start` on, newest first, however many pages that takes.
  static func read(
    _ inbox: any HistoryInbox, from start: Date, until end: Date
  ) async throws(NtfyError) -> [StoredMessage] {
    var messages: [StoredMessage] = []
    var seen: Set<MessageRef> = []
    var offset = 0
    while true {
      let page = try await inbox.entries(
        HistoryQuery(since: start, until: end, limit: pageSize, offset: offset))
      // A message stored between two pages moves the rows down, so one can come twice.
      messages += page.filter {
        seen.insert(MessageRef(topic: $0.message.topic, id: $0.message.id)).inserted
      }
      guard page.count == pageSize else { return messages }
      offset += pageSize
    }
  }

  /// `messages` are one group's, newest first. A monitor that is down again has not recovered,
  /// also when that newest Down needs nobody.
  fileprivate static func state(of messages: [StoredMessage], since: Date) -> MessageGroup.State {
    guard let newest = messages.first else { return .rest }
    guard let outage = newest.message.outage else {
      return messages.contains(where: \.waits) ? .open : .rest
    }
    guard let down = messages.first(where: { $0.message.outage?.isUp == false }) else {
      return .rest
    }
    if outage.isUp { return newest.message.time >= since ? .recovered : .rest }
    return down.waits ? .open : .rest
  }

  private static func outagesFirst(_ groups: [MessageGroup]) -> [MessageGroup] {
    groups.filter(\.isOutage) + groups.filter { !$0.isOutage }
  }
}

extension MessageGroup {
  /// What says the same thing, for every view: each group newest first, the groups in the order of
  /// their newest message. It drops nothing, muted topics included.
  public static func byKey(
    _ messages: [StoredMessage]
  ) -> [(key: String, messages: [StoredMessage])] {
    var keys: [String] = []
    var members: [String: [StoredMessage]] = [:]
    for stored in messages.sorted(by: { $0.message.time > $1.message.time }) {
      let key = stored.message.groupKey
      if members[key] == nil { keys.append(key) }
      members[key, default: []].append(stored)
    }
    return keys.map { ($0, members[$0] ?? []) }
  }

  /// The History log's groups, newest first. A monitor's Downs and the Up that ended them stay
  /// together, on the day of the newest of them; what repeats is one group per calendar day.
  public static func log(_ messages: [StoredMessage], calendar: Calendar) -> [MessageGroup] {
    var groups: [MessageGroup] = []
    for (key, all) in byKey(messages) {
      // Newest first: an Up starts an outage and the Downs before it join it.
      var units: [[StoredMessage]] = []
      for stored in all {
        if units.isEmpty || stored.message.outage?.isUp != false {
          units.append([stored])
        } else {
          units[units.count - 1].append(stored)
        }
      }
      var days: [Date: [StoredMessage]] = [:]
      for unit in units {
        guard let newest = unit.first else { continue }
        days[calendar.startOfDay(for: newest.message.time), default: []] += unit
      }
      for members in days.values {
        let state = Glance.state(of: members, since: .distantPast)
        MessageGroup(key: key, members, state: state).map { groups.append($0) }
      }
    }
    return groups.sorted {
      ($0.last, $0.messages.first?.message.id ?? "")
        > ($1.last, $1.messages.first?.message.id ?? "")
    }
  }

  /// When the outage that still lasts began: its first Down. nil unless the newest message is one.
  public var downSince: Date? {
    messages.prefix { $0.message.outage?.isUp == false }.last?.message.time
  }

  /// nil without a message.
  fileprivate init?(key: String, _ messages: [StoredMessage], state: State) {
    guard let newest = messages.first?.message, let oldest = messages.last?.message else {
      return nil
    }
    let title = newest.outage?.monitor.trimmingCharacters(in: .whitespaces) ?? newest.title ?? ""
    self.key = key
    topic = newest.topic
    self.title = title.isEmpty ? newest.topic : title
    line = newest.firstLine
    let downs = messages.filter { $0.message.outage?.isUp != true }.count
    count = downs > 0 ? downs : messages.count
    priority = messages.map(\.message.priority).max() ?? newest.priority
    first = oldest.time
    last = newest.time
    self.messages = messages
    actions = newest.actions
    self.state = state
  }

  /// The newest message is a monitor's Down or Up.
  public var isOutage: Bool { messages.first?.message.outage != nil }

  /// How long the last outage of a recovered group lasted: from the first Down after the Up
  /// before it, so a repeated Down does not restart it, to the Up that ended it.
  public var outageLength: TimeInterval {
    let downs = messages.drop { $0.message.outage?.isUp == true }
      .prefix { $0.message.outage?.isUp != true }
    guard let start = downs.last?.message.time else { return 0 }
    return last.timeIntervalSince(start)
  }
}

extension StoredMessage {
  fileprivate var waits: Bool { message.priority >= .high && !isAcknowledged }
}

extension NtfyMessage {
  /// A monitor's Down or Up, which pairs with others across days.
  public var isOutageReport: Bool { outage != nil }
}

extension NtfyMessage {
  private static let keyLineLength = 60

  /// What an Uptime Kuma title says: `<monitor> Down [Uptime-Kuma]`, or `Up`.
  fileprivate var outage: (monitor: String, isUp: Bool)? {
    guard let title else { return nil }
    for (word, isUp) in [("Down", false), ("Up", true)] {
      let suffix = "\(word) [Uptime-Kuma]"
      guard title.hasSuffix(suffix) else { continue }
      let monitor = String(title.dropLast(suffix.count))
      // "Backup [Uptime-Kuma]" is no state.
      guard monitor.last?.isWhitespace ?? true else { return nil }
      return (monitor, isUp)
    }
    return nil
  }

  fileprivate var firstLine: String {
    body.split(whereSeparator: \.isNewline).lazy
      .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
  }

  /// Numbers do not tell two messages apart: "Build 9" and "Build 10" are one group.
  fileprivate var groupKey: String {
    if let outage { return "outage\n\(topic)\n\(outage.monitor)" }
    if isQuestion { return "question\n\(topic)\n\(id)" }
    let line = Self.maskingNumbers(firstLine).prefix(Self.keyLineLength)
    return "message\n\(topic)\n\(Self.maskingNumbers(title ?? ""))\n\(line)"
  }

  private static func maskingNumbers(_ text: String) -> String {
    text.replacing(/[0-9]+/, with: "#")
  }
}
