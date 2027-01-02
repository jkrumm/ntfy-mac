import Foundation

/// Time source. Production uses the system clock; tests advance a fake by hand.
public protocol Clock: Sendable {
  func now() -> Date
  func sleep(for duration: Duration) async throws
}

/// A live subscription to ntfy topics.
public protocol MessageStream: Sendable {
  /// Yields every event of one connection. The contract for the consumer:
  /// - A normal finish means the server closed the connection cleanly; reconnect with `since`.
  /// - A failure finishes the stream with an `NtfyError` (`AsyncThrowingStream` cannot carry a
  ///   typed failure in the current stdlib).
  /// - A consumer stops the subscription by cancelling its own task; that never yields an error.
  func events(topics: [String], since: String?) -> AsyncThrowingStream<StreamEvent, any Error>
}

/// One-shot catch-up: what the topics cached after the given id. Messages, deletes and clears in
/// stream order, no other event.
public protocol MessagePoller: Sendable {
  func poll(topics: [String], since: String?) async throws(NtfyError) -> [StreamEvent]
}

/// The topics the account is subscribed to on the server.
public protocol TopicSource: Sendable {
  func subscribedTopics() async throws(NtfyError) -> [String]
}

/// Id of the last message that was fully processed, the resume point after a restart.
public protocol CursorStore: Sendable {
  func load() async throws(NtfyError) -> String?
  func save(_ id: String) async throws(NtfyError)
}

/// Something that happened to the machine, independent of the server.
public enum SystemEvent: Sendable, Hashable {
  /// The system woke: a full wake, or a dark wake with the displays still off.
  case didWake
  case willSleep
  /// The displays went dark (idle, lid closed or system sleep): nobody is looking at the Mac.
  case screensDidSleep
  /// The displays came back: someone is at the Mac.
  case screensDidWake
  /// The screen was locked: the user stepped away without the displays going dark yet.
  case screenLocked
  /// The screen was unlocked: the user is back at the Mac.
  case screenUnlocked
  /// The wall clock or the time zone was set.
  case clockChanged
  case pathChanged(online: Bool)
}

/// Power and network changes of the host.
public protocol SystemEvents: Sendable {
  /// True while the displays are dark now; `events()` only tells the changes.
  var displaysAsleep: Bool { get }
  func events() -> AsyncStream<SystemEvent>
}

/// Where the access token is kept (the Keychain in production).
public protocol SecretStore: Sendable {
  func token() async throws(NtfyError) -> String?
  /// `token()` for a caller that must not wait for a person: where the store would show a dialog,
  /// it throws instead.
  func tokenWithoutAsking() async throws(NtfyError) -> String?
  func setToken(_ token: String) async throws(NtfyError)
  /// True when an item was there and is removed now.
  @discardableResult
  func deleteToken() async throws(NtfyError) -> Bool
  /// True when `token()` answers with a value given for this run only, never to be stored.
  var isRunOnly: Bool { get }
}

extension SecretStore {
  public var isRunOnly: Bool { false }

  /// A store that never shows a dialog reads the same either way.
  public func tokenWithoutAsking() async throws(NtfyError) -> String? { try await token() }
}

/// Why a summary notification stands in for messages.
public enum MissedSummaryCause: Sendable, Hashable {
  /// They arrived while the app was away, or during quiet hours.
  case away
  /// They arrived while a video meeting was going on.
  case meeting
}

/// Shows notifications and withdraws them again.
public protocol NotificationPoster: Sendable {
  /// Shows `content`. A notification already delivered under the same `identifier` is replaced:
  /// the adapter removes it, then adds the new one, so an update (or a re-alert) makes noise again.
  func post(_ content: NotificationContent) async throws(NtfyError)
  /// One notification standing in for `count` messages that were held back or missed.
  func postMissedSummary(count: Int, oldestTopic: String, cause: MissedSummaryCause)
    async throws(NtfyError)
  /// The digest of what was missed while away: `title` and the summary `body`; a click opens the
  /// History window on `messages`, the ones the text was made from, or like the missed-message
  /// summary does when there are none.
  func postDigest(title: String, body: String, messages: [MessageRef]) async throws(NtfyError)
  /// A silent, passive note about the app itself; a click opens the History window like the
  /// digest does.
  func postNotice(title: String, body: String) async throws(NtfyError)
  /// Withdraws delivered notifications. Unknown identifiers are ignored.
  func remove(identifiers: [String]) async
  /// The identifiers of the message notifications currently shown, without summaries and digests.
  func deliveredIdentifiers() async -> Set<String>
}

/// Persistent message history as the ingest and delivery layers use it.
///
/// A message with the same `sequenceID` (falling back to `id`) as an earlier one in its topic
/// supersedes it: queries return only the newest, non-withdrawn row of each sequence.
public protocol HistoryStore: Sendable {
  /// Returns `true` if the message was new; the dedup key is topic + id.
  @discardableResult
  func append(_ message: NtfyMessage) async throws(NtfyError) -> Bool
  /// Id of the newest stored message, as `doctor` reports it. The stream resumes from `CursorStore`.
  func lastMessageID() async throws(NtfyError) -> String?

  /// Records that the message was shown.
  func markNotified(topic: String, id: String, at time: Date) async throws(NtfyError)
  /// Stored messages that were never shown and are not acknowledged, oldest first (reconcile).
  /// One that was only read is still listed.
  func unnotified(limit: Int, offset: Int) async throws(NtfyError) -> [NtfyMessage]

  /// The server deleted the sequence (`message_delete`): hide every row of it.
  func withdraw(topic: String, sequenceID: String) async throws(NtfyError)
  /// The server cleared the sequence (`message_clear`): mark it read and acknowledged. Rows already
  /// acknowledged stay as they are: the server repeats a clear, and a reminder or an unread mark
  /// set since must survive it.
  func markCleared(topic: String, sequenceID: String) async throws(NtfyError)

  /// Drops rows beyond the policy and returns how many went.
  @discardableResult
  func prune(policy: RetentionPolicy, now: Date) async throws(NtfyError) -> Int
}

/// What the user does with stored messages: browse, read, acknowledge, snooze.
public protocol HistoryInbox: Sendable {
  /// Newest first.
  func entries(_ query: HistoryQuery) async throws(NtfyError) -> [StoredMessage]

  /// The next `query.limit` matches older than `position`, newest first; `query.offset` is not used.
  /// Anchored on a message, so one arriving meanwhile shifts nothing.
  func entries(_ query: HistoryQuery, after position: HistoryPosition) async throws(NtfyError)
    -> [StoredMessage]
  /// The marks of every match from the newest down to and including `position`, or of every match
  /// without one, newest first. `limit` and `offset` are not used.
  func marks(_ query: HistoryQuery, through position: HistoryPosition?) async throws(NtfyError)
    -> [HistoryMark]

  /// One visible message by its key, nil when unknown, withdrawn or superseded. Callbacks from outside the
  /// process (a notification click) go through this, never through ids they carry.
  func message(topic: String, id: String) async throws(NtfyError) -> StoredMessage?

  /// How many messages match, ignoring `limit` and `offset` (the total behind a paged `entries`).
  func count(_ query: HistoryQuery) async throws(NtfyError) -> Int
  /// Every topic with visible messages, newest message first (ties by name).
  func topics() async throws(NtfyError) -> [TopicSummary]

  func markRead(topic: String, id: String) async throws(NtfyError)
  /// Makes a read message unread again; acknowledgement stays.
  func markUnread(topic: String, id: String) async throws(NtfyError)
  func markAllRead(topic: String) async throws(NtfyError)
  /// Acknowledging also marks the message read and drops its reminder.
  func acknowledge(topic: String, id: String) async throws(NtfyError)
  /// Not yet acknowledged and at least `minPriority`, oldest first.
  func unacknowledged(minPriority: Priority) async throws(NtfyError) -> [StoredMessage]
  /// How many of those each topic has; a topic with none is left out.
  func unacknowledgedCounts(minPriority: Priority) async throws(NtfyError) -> [String: Int]

  func snooze(topic: String, id: String, until: Date) async throws(NtfyError)
  /// Drops the reminder that is set for `time` or earlier; one set for later stays.
  func clearReminder(topic: String, id: String, through time: Date) async throws(NtfyError)
  /// Snoozed messages whose time has come, earliest first.
  func dueReminders(now: Date) async throws(NtfyError) -> [StoredMessage]
  /// The earliest reminder later than `after`, nil when there is none.
  func nextReminder(after: Date) async throws(NtfyError) -> Date?
}

extension HistoryInbox {
  /// "Read all": marks the unread messages of every topic `include` takes read and leaves what is
  /// open open. Returns how many messages that were.
  @discardableResult
  public func markAllRead(where include: @Sendable (String) -> Bool) async throws(NtfyError)
    -> Int
  {
    var count = 0
    for summary in try await topics() where summary.unread > 0 && include(summary.topic) {
      try await markAllRead(topic: summary.topic)
      count += summary.unread
    }
    return count
  }
}

/// Tells an in-process observer that the history changed.
public protocol HistoryObserving: Sendable {
  /// One element after a committed write (append, read, acknowledge, snooze, withdraw, clear,
  /// prune), starting from the subscription: no replay. Bursts coalesce: a consumer that has not
  /// caught up sees one element for any number of writes. Only writes made through this object
  /// are signalled; another process's writes (there are none today: the CLI goes through the
  /// app) are not.
  func changes() -> AsyncStream<Void>
}

/// User-editable settings.
public protocol ConfigStore: Sendable {
  func load() async throws(NtfyError) -> Config
  /// Like `load`, but a file that exists and is unreadable or malformed is an error rather than an
  /// empty config. For callers that act on "nothing configured" (`doctor`, `setup`).
  func loadChecked() async throws(NtfyError) -> Config
  func save(_ config: Config) async throws(NtfyError)
  /// Read-modify-write as one step, so a concurrent writer's change is not reverted by a stale
  /// snapshot. Prefer this to `load` + `save` for anything but a full replace.
  func update(_ change: @Sendable (inout Config) -> Void) async throws(NtfyError)
}

extension ConfigStore {
  /// Stores that cannot hold a malformed file (in-memory fakes) just load.
  public func loadChecked() async throws(NtfyError) -> Config {
    try await load()
  }
}
