import Foundation
import NtfyCore

/// One sender's action of one message.
public struct ActionID: Sendable, Hashable {
  public let message: MessageKey
  public let index: Int

  public init(message: MessageKey, index: Int) {
    self.message = message
    self.index = index
  }
}

public enum SenderActionState: Sendable, Hashable {
  case running
  case done
  /// The text is on the clipboard; shown for `HistoryModel.copiedDuration`. The id tells one
  /// copy from the next, so an older timer does not end a newer one's moment.
  case copied(UUID)
}

/// What the window can do to messages. Each action refreshes afterwards, so the model is right
/// without waiting for the history signal. A `key` of nil means the message on screen
/// (`shownKey`); an action on nothing does nothing.
extension HistoryModel: SenderActionReporting {
  /// The Acknowledge button belongs on this message: its priority needs one and it has none yet.
  public func canAcknowledge(_ detail: MessageDetail) -> Bool {
    acknowledgePolicy.isPending(
      priority: detail.priority, isAcknowledged: detail.isAcknowledged,
      isQuestion: detail.question != nil)
  }

  /// Runs the sender's action at `index` of the message `key`, which the view takes from the
  /// message on screen and never from the selection. A second call while it runs does nothing.
  public func perform(actionAt index: Int, of key: MessageKey) async {
    let id = ActionID(message: key, index: index)
    guard actionStates[id] != .running else { return }
    var shown = detail.flatMap { $0.key == key ? $0.actions : nil }
    if case .open(let options) = detail?.question?.status(at: clock.now()), detail?.key == key {
      shown = (shown ?? []) + options
    }
    let action = shown?.first { $0.index == index }
    let label = action?.label ?? "Action"
    let what = ActionFailure.action(label)
    guard let responses = handles?.responses else {
      return noteFailure(what, ActionFailure.noHistory)
    }
    actionStates[id] = .running
    let outcome = await responses.run(
      actionAt: index, of: MessageRef(topic: key.topic, id: key.id))
    if outcome == .completed, action?.kind == MessageAction.Kind.copy.name {
      showCopied(id)
    } else {
      actionStates[id] = outcome == .completed ? .done : nil
    }
    report(outcome, of: what)
    await refresh()
  }

  static var copiedDuration: Duration { .seconds(2) }

  /// "Copied" is a moment, not a state of the message: a second copy starts it again.
  private func showCopied(_ id: ActionID) {
    let shown = SenderActionState.copied(UUID())
    actionStates[id] = shown
    Task {
      do { try await clock.sleep(for: Self.copiedDuration) } catch { return }
      if actionStates[id] == shown { actionStates[id] = nil }
    }
  }

  /// Gives the shown question the answer at `place`, counted from 1, as the keys do. False when
  /// no open question with that many options is on screen.
  @discardableResult
  public func answerShownQuestion(_ place: Int) -> Bool {
    guard isDetailCurrent, let detail,
      case .open(let options) = detail.question?.status(at: clock.now()),
      options.indices.contains(place - 1)
    else { return false }
    let index = options[place - 1].index
    Task { await perform(actionAt: index, of: detail.key) }
    return true
  }

  /// Acknowledges the message (which also reads it) and withdraws its notification.
  public func acknowledge(_ key: MessageKey? = nil) async {
    guard let key = key ?? shownKey else { return }
    await record("Not acknowledged") { handles throws(NtfyError) in
      try await handles.delivery.acknowledge(topic: key.topic, id: key.id)
    }
  }

  /// Settles one view: acknowledges its open and waiting messages, which withdraws their
  /// notifications, and marks it read. Open touches only the messages it holds, "All messages"
  /// no topic hidden from it. A question that still waits stays: its buttons are where it is
  /// answered.
  public func clear(_ scope: Scope) async {
    await record("Not cleared") { handles throws(NtfyError) in
      let stored = try await config.loadChecked()
      let now = clock.now()
      var pending = try await handles.inbox.unacknowledged(
        minPriority: AcknowledgePolicy(config: stored).clearThreshold
      ).filter { !$0.isOpenQuestion(at: now) }
      var shown: [StoredMessage] = []
      var topicsToRead: [String] = []
      switch scope {
      case .open:
        shown = try await openMessages(in: handles.inbox, config: stored)
        let keys = Set(shown.map { MessageKey(topic: $0.message.topic, id: $0.message.id) })
        pending = pending.filter {
          keys.contains(MessageKey(topic: $0.message.topic, id: $0.message.id))
        }
      case .all:
        pending = pending.filter { !hiddenTopics.contains($0.message.topic) }
        topicsToRead = shownInAll.map(\.topic)
      case .topic(let name):
        pending = pending.filter { $0.message.topic == name }
        topicsToRead = [name]
      }
      for entry in pending {
        try await handles.delivery.acknowledge(topic: entry.message.topic, id: entry.message.id)
      }
      for entry in shown where !entry.isRead {
        try await handles.inbox.markRead(topic: entry.message.topic, id: entry.message.id)
      }
      for name in topicsToRead { try await handles.inbox.markAllRead(topic: name) }
    }
  }

  /// Whether `clear(_:)` would change anything in this view.
  public func canClear(_ scope: Scope) -> Bool {
    switch scope {
    case .open:
      clearableByTopic.keys.contains { !settings(for: $0).mute }
    case .all:
      totalUnread > 0 || clearableByTopic.keys.contains { !hiddenTopics.contains($0) }
    case .topic(let name):
      clearableByTopic[name] != nil || topics.contains { $0.topic == name && $0.unread > 0 }
    }
  }

  /// Unread messages of "All messages": the topics hidden from it do not count.
  public var totalUnread: Int {
    topics.reduce(0) { $0 + (hiddenTopics.contains($1.topic) ? 0 : $1.unread) }
  }

  /// "Read All" of one view: marks it read and acknowledges nothing, so what is open stays open.
  public func readAll(_ scope: Scope) async {
    await record("Not marked as read") { handles throws(NtfyError) in
      switch scope {
      case .open:
        let shown = try await openMessages(in: handles.inbox, config: config.loadChecked())
        for entry in shown where !entry.isRead {
          try await handles.inbox.markRead(topic: entry.message.topic, id: entry.message.id)
        }
      case .all:
        let hidden = try await config.loadChecked().hiddenFromAll
        try await handles.inbox.markAllRead { !hidden.contains($0) }
      case .topic(let name):
        try await handles.inbox.markAllRead(topic: name)
      }
    }
  }

  /// Whether `readAll(_:)` would change anything in this view.
  public func canRead(_ scope: Scope) -> Bool {
    switch scope {
    case .open: holdsUnreadOpen
    case .all: totalUnread > 0
    case .topic(let name): topics.contains { $0.topic == name && $0.unread > 0 }
    }
  }

  /// The Open view answers from what it lists. Seen from another view (the sidebar's menu) it
  /// goes by the topics that hold something open, so the history is not read for it.
  private var holdsUnreadOpen: Bool {
    if openOnly, !isNarrowing { return loaded.contains { !$0.isRead } }
    return topics.contains {
      $0.unread > 0 && clearableByTopic[$0.topic] != nil && !settings(for: $0.topic).mute
    }
  }

  public func markRead(_ key: MessageKey? = nil) async {
    guard let key = key ?? shownKey else { return }
    await perform("Not marked as read") { inbox throws(NtfyError) in
      try await inbox.markRead(topic: key.topic, id: key.id)
    }
  }

  public func markUnread(_ key: MessageKey? = nil) async {
    guard let key = key ?? shownKey else { return }
    await perform("Not marked as unread") { inbox throws(NtfyError) in
      try await inbox.markUnread(topic: key.topic, id: key.id)
    }
  }

  /// Shows the message again as a notification at the choice's time.
  public func remind(_ choice: RemindChoice, _ key: MessageKey? = nil) async {
    guard let key = key ?? shownKey else { return }
    let time = choice.time(from: clock.now(), calendar: calendar)
    await record("Reminder not set") { handles throws(NtfyError) in
      let known = try await handles.messages.remind(topic: key.topic, id: key.id, until: time)
      if !known { log("remind: no message \(key.topic)/\(key.id)") }
    }
  }

  /// Deletes the message (its whole sequence) and withdraws its notification. A selection on it is
  /// cleared once it is gone.
  public func delete(_ key: MessageKey? = nil) async {
    guard let key = key ?? shownKey else { return }
    await record("Not deleted") { handles throws(NtfyError) in
      _ = try await handles.messages.delete(topic: key.topic, id: key.id)
      if key == selection { clearSelection() }
    }
  }

  /// Deletes every message of the topic. A selection inside it is cleared, and a filter on it is
  /// dropped, since the topic is gone.
  public func deleteAll(topic: String) async {
    await record("Not deleted") { handles throws(NtfyError) in
      _ = try await handles.messages.deleteAll(topic: topic)
      if selection?.topic == topic { clearSelection() }
      if selectedTopic == topic { selectedTopic = nil }
    }
  }

  /// Shows that an action could not be saved.
  public func noteFailure(_ what: String, _ error: NtfyError) {
    log("\(what): \(error)")
    actionFailure = ActionFailure.text(what, error)
  }

  public func clearActionFailure() { actionFailure = nil }

  /// Opens the shown message's click URL, which `MessageDetail` already limited to http,
  /// https and mailto. False when there is none or nothing could open it.
  public func openClickURL() async -> Bool {
    guard isDetailCurrent, let url = detail?.clickURL else { return false }
    return await opener.open(url)
  }

  /// Opens a link from a message (its click URL or a `view` action) in the default app. Only
  /// http, https and mailto open; false for anything else or when nothing could open it.
  public func open(_ url: URL) async -> Bool {
    guard let allowed = URLPolicy.openable(url) else { return false }
    return await opener.open(allowed)
  }

  /// A link followed in a message's text; one that does not open says so in the strip.
  public func follow(_ url: URL) async {
    guard await !open(url) else { return }
    log("Link not opened: \(url.scheme ?? "no scheme")")
    actionFailure = "Link not opened"
  }

  /// Everything the filters match, not just the loaded page, as a file for the save panel.
  /// nil when there is nothing to export or no history to read; throws when reading or encoding
  /// fails.
  ///
  /// The read is pinned to the moment it starts (`until`), and capped at the count then, so a
  /// message arriving between pages cannot shift the paging; rows are also de-duplicated by key.
  public func export(_ format: ExportFormat) async throws(NtfyError) -> HistoryExport? {
    guard let inbox = handles?.inbox else { return nil }
    let started = clock.now()
    if openOnly {
      let open = try await openList(in: inbox, config: config.loadChecked())
      guard !open.isEmpty else { return nil }
      return try HistoryExporter.export(open, as: format, scope: nil, now: started)
    }
    let total = try await inbox.count(currentQuery(limit: 0, until: started))
    var messages: [StoredMessage] = []
    var seen: Set<MessageKey> = []
    var read = 0
    // Known: rows inserted mid-export with an earlier server timestamp can shift offsets
    // (bounded by `until`, de-duplicated by key).
    while messages.count < total {
      let page = try await inbox.entries(
        currentQuery(limit: Self.exportPageSize, offset: read, until: started))
      read += page.count
      for stored in page
      where seen.insert(MessageKey(topic: stored.message.topic, id: stored.message.id)).inserted {
        messages.append(stored)
      }
      if page.count < Self.exportPageSize { break }
    }
    guard !messages.isEmpty else { return nil }
    return try HistoryExporter.export(messages, as: format, scope: selectedTopic, now: started)
  }

  // MARK: Helpers

  static var exportPageSize: Int { 500 }

  private func perform(
    _ failure: String, _ work: (any HistoryInbox) async throws(NtfyError) -> Void
  ) async {
    await record(failure) { handles throws(NtfyError) in try await work(handles.inbox) }
  }

  /// Runs a write: its success drops the line about the last failed one.
  func record(
    _ failure: String, _ work: (PipelineHandles) async throws(NtfyError) -> Void
  ) async {
    guard let handles else { return noteFailure(failure, ActionFailure.noHistory) }
    do throws(NtfyError) {
      try await work(handles)
      actionFailure = nil
    } catch {
      noteFailure(failure, error)
    }
    await refresh()
  }
}

/// The attachment previews: fetched on demand, per message, so several can load at once and
/// selecting another message does not cancel one.
extension HistoryModel {
  public func attachmentState(for key: MessageKey) -> AttachmentState {
    attachments[key] ?? .idle
  }

  /// Starts downloading the selected message's attachment; `attachments[key]` follows. Does nothing
  /// without one, or while its download runs. An expired attachment is still handed to the
  /// fetcher, which answers from its cache and fails it without a request when the file is gone.
  public func loadAttachment(for key: MessageKey) {
    guard let file = detail.flatMap({ $0.key == key ? $0.attachment : nil }),
      let fetcher = handles?.attachments
    else { return }
    if case .loading = attachmentState(for: key) { return }
    attachments[key] = .loading
    attachmentTasks[key] = Task {
      let outcome: AttachmentState
      do throws(NtfyError) {
        outcome = .ready(try await fetcher.fetch(file.source))
      } catch {
        outcome = .failed(Self.describe(error))
      }
      guard !Task.isCancelled else { return }
      attachments[key] = outcome
      attachmentTasks[key] = nil
    }
  }

  /// Stops a running download and returns to idle; a finished one stays as it is.
  public func cancelAttachment(for key: MessageKey) {
    attachmentTasks[key]?.cancel()
    attachmentTasks[key] = nil
    if case .ready = attachmentState(for: key) { return }
    attachments[key] = nil
  }

  private static func describe(_ error: NtfyError) -> String {
    switch error {
    case .unauthorized: "The server refused access."
    case .serverUnreachable: "The server could not be reached."
    case .redirected: "The server redirected the request."
    case .invalidResponse(let detail): detail.prefix(1).uppercased() + detail.dropFirst() + "."
    default: "The attachment could not be loaded."
    }
  }
}
