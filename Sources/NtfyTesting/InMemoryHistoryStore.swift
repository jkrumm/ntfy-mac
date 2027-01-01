import Foundation
import NtfyCore

/// Keeps history in memory with the same observable contract as the SQLite store.
public actor InMemoryHistoryStore: HistoryStore, HistoryInbox, HistoryObserving {
  struct Row {
    var stored: StoredMessage
    var sequenceID: String
    var withdrawn = false
  }

  var rows: [Row] = []
  let clock: any NtfyCore.Clock
  private let signal = ChangeSignal()
  private var acknowledgeFailure: NtfyError?
  private var appendFailure: NtfyError?
  private var appendsBeforeFailure = 0
  private var clearReminderFailure: NtfyError?
  private var readFailure: NtfyError?
  private var withdrawFailure: NtfyError?
  private var afterEntries: (@Sendable (HistoryQuery) async -> Void)?
  private var beforeMessage: (@Sendable (String) async -> Void)?
  private var afterDueReminders: (@Sendable () async -> Void)?
  private var duringClearReminder: (@Sendable () async -> Void)?
  /// Every query `entries` was asked, and how often `unacknowledged` was called.
  public private(set) var entriesQueries: [HistoryQuery] = []
  public private(set) var unacknowledgedReadCount = 0
  /// How often one message was asked for in full.
  public private(set) var messageReadCount = 0

  public init(clock: any NtfyCore.Clock = FakeClock()) {
    self.clock = clock
  }

  /// Fires after every mutation, like the SQLite store.
  public nonisolated func changes() -> AsyncStream<Void> { signal.stream() }

  /// Makes `acknowledge` throw `failure`, or work again with `nil`.
  public func setAcknowledgeFailure(_ failure: NtfyError?) {
    acknowledgeFailure = failure
  }

  /// Makes `append` throw `failure` once `successes` more appends went through, or work again
  /// with `nil`.
  public func setAppendFailure(_ failure: NtfyError?, afterSuccesses successes: Int = 0) {
    appendFailure = failure
    appendsBeforeFailure = successes
  }

  /// Runs `hook` after each `entries` read has taken its snapshot, before it returns: a message
  /// arriving between two pages of a read.
  public func setAfterEntries(_ hook: (@Sendable (HistoryQuery) async -> Void)?) {
    afterEntries = hook
  }

  /// Runs `hook` with the message id before each `message` read looks the message up, so a test
  /// can hold that read.
  public func setBeforeMessage(_ hook: (@Sendable (String) async -> Void)?) {
    beforeMessage = hook
  }

  /// Runs `hook` after each `dueReminders` read has taken its snapshot, before it returns.
  public func setAfterDueReminders(_ hook: (@Sendable () async -> Void)?) {
    afterDueReminders = hook
  }

  /// Runs `hook` inside `clearReminder`, before it clears, so a test can run a wake while a clear is in flight.
  public func setDuringClearReminder(_ hook: (@Sendable () async -> Void)?) {
    duringClearReminder = hook
  }

  /// Makes `entries` and `message` throw `failure`, or work again with `nil`.
  public func setReadFailure(_ failure: NtfyError?) {
    readFailure = failure
  }

  /// Makes `withdraw` throw `failure`, or work again with `nil`.
  public func setWithdrawFailure(_ failure: NtfyError?) {
    withdrawFailure = failure
  }

  /// Makes `clearReminder` throw `failure`, or work again with `nil`.
  public func setClearReminderFailure(_ failure: NtfyError?) {
    clearReminderFailure = failure
  }

  @discardableResult
  public func append(_ message: NtfyMessage) throws(NtfyError) -> Bool {
    if let appendFailure {
      if appendsBeforeFailure == 0 { throw appendFailure }
      appendsBeforeFailure -= 1
    }
    if rows.contains(where: {
      $0.stored.message.topic == message.topic && $0.stored.message.id == message.id
    }) {
      return false
    }
    rows.append(
      Row(stored: StoredMessage(message: message), sequenceID: message.sequenceID ?? message.id))
    signal.fire()
    return true
  }

  public func lastMessageID() -> String? { rows.last?.stored.message.id }

  public func markNotified(topic: String, id: String, at time: Date) {
    change(topic: topic, id: id) { $0.notifiedAt = $0.notifiedAt ?? time }
  }

  public func unnotified(limit: Int, offset: Int) -> [NtfyMessage] {
    let pending = visible().filter { $0.stored.notifiedAt == nil && $0.stored.ackedAt == nil }
    return Array(pending.dropFirst(max(offset, 0)).prefix(max(limit, 0))).map(\.stored.message)
  }

  public func withdraw(topic: String, sequenceID: String) throws(NtfyError) {
    if let withdrawFailure { throw withdrawFailure }
    for index in rows.indices where rows[index].matches(topic: topic, sequenceID: sequenceID) {
      rows[index].withdrawn = true
    }
    signal.fire()
  }

  public func markCleared(topic: String, sequenceID: String) {
    let now = clock.now()
    for index in rows.indices
    where rows[index].matches(topic: topic, sequenceID: sequenceID)
      && rows[index].stored.ackedAt == nil
    {
      rows[index].stored.settle(at: now)
    }
    signal.fire()
  }

  @discardableResult
  public func prune(policy: RetentionPolicy, now: Date) -> Int {
    let cutoff = now.addingTimeInterval(-policy.maxAge)
    var kept: [Row] = []
    var perTopic: [String: Int] = [:]
    for row in rows.reversed() {
      let topic = row.stored.message.topic
      let count = perTopic[topic, default: 0]
      guard row.stored.message.time >= cutoff, count < max(policy.maxPerTopic, 0) else { continue }
      perTopic[topic] = count + 1
      kept.append(row)
    }
    let removed = rows.count - kept.count
    rows = kept.reversed()
    if removed > 0 { signal.fire() }
    return removed
  }

  /// Oldest first: not withdrawn, and not superseded by a newer row of the same sequence.
  func visible() -> [Row] {
    let ordered = rows.enumerated().sorted {
      ($0.element.time, $0.offset) < ($1.element.time, $1.offset)
    }
    var seen = Set<[String]>()
    var result: [Row] = []
    for row in ordered.reversed().map(\.element) {
      let isNewest = seen.insert([row.topic, row.sequenceID]).inserted
      if isNewest, !row.withdrawn { result.append(row) }
    }
    return result.reversed()
  }

  func change(topic: String, id: String, _ edit: (inout StoredMessage) -> Void) {
    for index in rows.indices
    where rows[index].stored.message.topic == topic && rows[index].stored.message.id == id {
      edit(&rows[index].stored)
    }
    signal.fire()
  }
}

extension InMemoryHistoryStore.Row {
  var topic: String { stored.message.topic }
  var time: Date { stored.message.time }

  fileprivate func matches(topic: String, sequenceID: String) -> Bool {
    self.topic == topic && self.sequenceID == sequenceID
  }
}

extension StoredMessage {
  /// Read, acknowledged and no longer to be reminded of.
  mutating func settle(at now: Date) {
    readAt = readAt ?? now
    ackedAt = ackedAt ?? now
    remindAt = nil
  }
}

extension InMemoryHistoryStore {
  public func entries(_ query: HistoryQuery) async throws(NtfyError) -> [StoredMessage] {
    entriesQueries.append(query)
    if let readFailure { throw readFailure }
    let page = Array(matching(query).dropFirst(max(query.offset, 0)).prefix(max(query.limit, 0)))
    await afterEntries?(query)
    return page
  }

  public func entries(_ query: HistoryQuery, after position: HistoryPosition)
    async throws(NtfyError) -> [StoredMessage]
  {
    entriesQueries.append(query)
    if let readFailure { throw readFailure }
    let order = storeOrder()
    let anchor = order[[position.topic, position.id]] ?? Int.max
    let older = matching(query).filter {
      ($0.message.time, order[[$0.message.topic, $0.message.id]] ?? 0) < (position.time, anchor)
    }
    let page = Array(older.prefix(max(query.limit, 0)))
    await afterEntries?(query)
    return page
  }

  public func marks(_ query: HistoryQuery, through position: HistoryPosition?)
    throws(NtfyError) -> [HistoryMark]
  {
    if let readFailure { throw readFailure }
    var matches = matching(query)
    if let position {
      let order = storeOrder()
      let anchor = order[[position.topic, position.id]] ?? 0
      matches = matches.filter {
        ($0.message.time, order[[$0.message.topic, $0.message.id]] ?? 0) >= (position.time, anchor)
      }
    }
    return matches.map {
      HistoryMark(
        position: $0.position, readAt: $0.readAt, ackedAt: $0.ackedAt, remindAt: $0.remindAt)
    }
  }

  /// Newest first.
  private func matching(_ query: HistoryQuery) -> [StoredMessage] {
    let words = SearchWords(query.text)
    guard words.isSearchable else { return [] }
    return visible().map(\.stored).reversed().filter {
      query.accepts($0) && words.match($0.message)
    }
  }

  /// Where each message was stored, by topic and id.
  private func storeOrder() -> [[String]: Int] {
    Dictionary(
      rows.enumerated().map { ([$1.topic, $1.stored.message.id], $0) },
      uniquingKeysWith: { first, _ in first })
  }

  public func message(topic: String, id: String) async throws(NtfyError) -> StoredMessage? {
    messageReadCount += 1
    await beforeMessage?(id)
    if let readFailure { throw readFailure }
    return visible().map(\.stored).first { $0.message.topic == topic && $0.message.id == id }
  }

  public func count(_ query: HistoryQuery) -> Int { matching(query).count }

  public func topics() -> [TopicSummary] {
    let grouped = Dictionary(grouping: visible().map(\.stored), by: { $0.message.topic })
    return grouped.map { topic, entries in
      TopicSummary(
        topic: topic, total: entries.count, unread: entries.filter { !$0.isRead }.count,
        newest: entries.map(\.message.time).max() ?? .distantPast)
    }.sorted { ($1.newest, $0.topic) < ($0.newest, $1.topic) }
  }

  public func markUnread(topic: String, id: String) {
    change(topic: topic, id: id) { $0.readAt = nil }
  }

  public func markRead(topic: String, id: String) {
    let now = clock.now()
    change(topic: topic, id: id) { $0.readAt = $0.readAt ?? now }
  }

  public func markAllRead(topic: String) {
    let now = clock.now()
    for index in rows.indices where rows[index].topic == topic {
      rows[index].stored.readAt = rows[index].stored.readAt ?? now
    }
    signal.fire()
  }

  public func acknowledge(topic: String, id: String) throws(NtfyError) {
    if let acknowledgeFailure { throw acknowledgeFailure }
    let now = clock.now()
    change(topic: topic, id: id) { $0.settle(at: now) }
  }

  public func unacknowledged(minPriority: Priority) -> [StoredMessage] {
    unacknowledgedReadCount += 1
    return visible().map(\.stored).filter {
      $0.ackedAt == nil && $0.message.priority >= minPriority
    }
  }

  public func unacknowledgedCounts(minPriority: Priority) -> [String: Int] {
    let waiting = visible().map(\.stored).filter {
      $0.ackedAt == nil && $0.message.priority >= minPriority
    }
    return Dictionary(grouping: waiting, by: \.message.topic).mapValues(\.count)
  }

  public func snooze(topic: String, id: String, until: Date) {
    change(topic: topic, id: id) { $0.remindAt = until }
  }

  public func clearReminder(topic: String, id: String, through time: Date) async throws(NtfyError) {
    if let clearReminderFailure { throw clearReminderFailure }
    await duringClearReminder?()
    change(topic: topic, id: id) {
      if let remindAt = $0.remindAt, remindAt <= time { $0.remindAt = nil }
    }
  }

  public func nextReminder(after: Date) -> Date? {
    visible().compactMap(\.stored.remindAt).filter { $0 > after }.min()
  }

  public func dueReminders(now: Date) async -> [StoredMessage] {
    let due = visible().map(\.stored)
      .filter { ($0.remindAt ?? .distantFuture) <= now }
      .sorted { ($0.remindAt ?? .distantFuture) < ($1.remindAt ?? .distantFuture) }
    await afterDueReminders?()
    return due
  }
}

extension HistoryQuery {
  fileprivate func accepts(_ stored: StoredMessage) -> Bool {
    if let topic, stored.message.topic != topic { return false }
    if excludingTopics.contains(stored.message.topic) { return false }
    if let only,
      !only.contains(MessageRef(topic: stored.message.topic, id: stored.message.id))
    {
      return false
    }
    if unreadOnly, stored.readAt != nil { return false }
    if let unacknowledgedFrom,
      stored.ackedAt != nil || stored.message.priority < unacknowledgedFrom
    {
      return false
    }
    if let minPriority, stored.message.priority < minPriority { return false }
    if let since, stored.message.time < since { return false }
    if let until, stored.message.time > until { return false }
    return true
  }
}

/// A stand-in for the SQLite full-text match: every word of the query must start a word of the
/// title or body, case-insensitively.
private struct SearchWords {
  let words: [String]
  let isSearchable: Bool

  init(_ text: String?) {
    guard let text else {
      words = []
      isSearchable = true
      return
    }
    words = Self.split(text)
    isSearchable = !words.isEmpty
  }

  func match(_ message: NtfyMessage) -> Bool {
    let haystack = Self.split("\(message.title ?? "") \(message.body)")
    return words.allSatisfy { word in haystack.contains { $0.hasPrefix(word) } }
  }

  private static func split(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }
}
