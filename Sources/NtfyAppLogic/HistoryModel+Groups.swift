import Foundation
import NtfyCore

/// The messages a confirmed Delete removes: the ones that were there when it asked.
public struct HistoryDeletion: Sendable, Hashable {
  public let keys: [MessageKey]

  public var question: String {
    keys.count == 1 ? "Delete this message?" : "Delete these \(keys.count) messages?"
  }
}

/// What the window does to a row, which stands for every message of its group. A page can cut a
/// group in half, so each action reads the group whole first, and only what the filters and the
/// search match: what the list hides is never touched.
extension HistoryModel {
  /// The row to highlight: the group that holds the selection, which may be an older message.
  public var highlightedKey: MessageKey? {
    selection.map { key in groups.first { $0.holds(key) }?.key ?? key }
  }

  /// Done belongs on this group: it is open, or a message of it still repeats.
  public func canDone(_ row: HistoryRow) -> Bool {
    row.isOpen || row.messages.contains { canAcknowledge($0) }
  }

  /// Acknowledges every message of the group that holds `key`.
  public func done(_ key: MessageKey) async {
    await record("Not done") { handles throws(NtfyError) in
      let waiting = try await wholeGroup(of: key, in: handles.inbox).filter { !$0.isAcknowledged }
      try await each(waiting) { message throws(NtfyError) in
        try await handles.delivery.acknowledge(topic: message.topic, id: message.key.id)
      }
    }
  }

  public func setRead(_ isRead: Bool, groupOf key: MessageKey) async {
    let failure = isRead ? "Not marked as read" : "Not marked as unread"
    await record(failure) { handles throws(NtfyError) in
      let members = try await wholeGroup(of: key, in: handles.inbox)
      try await each(members) { message throws(NtfyError) in
        if isRead {
          try await handles.inbox.markRead(topic: message.topic, id: message.key.id)
        } else {
          try await handles.inbox.markUnread(topic: message.topic, id: message.key.id)
        }
      }
    }
  }

  /// What Delete on the group that holds `key` would remove, to ask about first.
  public func deletion(of key: MessageKey) async -> HistoryDeletion? {
    guard let inbox = handles?.inbox else {
      noteFailure("Not deleted", ActionFailure.noHistory)
      return nil
    }
    do throws(NtfyError) {
      let keys = try await wholeGroup(of: key, in: inbox).map(\.key)
      return keys.isEmpty ? nil : HistoryDeletion(keys: keys)
    } catch {
      noteFailure("Not deleted", error)
      return nil
    }
  }

  /// A selection that the delete removes moves to the next row, else to the one before.
  public func delete(_ deletion: HistoryDeletion) async {
    let chosen = selection.flatMap { deletion.keys.contains($0) ? $0 : nil }
    let neighbours = chosen.map(rowsAround) ?? []
    await record("Not deleted") { handles throws(NtfyError) in
      try await each(deletion.keys) { key throws(NtfyError) in
        _ = try await handles.messages.delete(topic: key.topic, id: key.id)
        if key == selection { clearSelection() }
      }
    }
    // Still empty: the chosen message is gone and nothing else was picked meanwhile.
    guard chosen != nil, selection == nil else { return }
    let next = neighbours.first { key in groups.contains { $0.holds(key) } }
    if let next { await select(next) }
  }

  /// The rows after the one that holds `key`, then the ones before it, nearest first.
  private func rowsAround(_ key: MessageKey) -> [MessageKey] {
    guard let index = groups.firstIndex(where: { $0.holds(key) }) else { return [] }
    return (groups[(index + 1)...] + groups[..<index].reversed()).map(\.key)
  }

  /// Every item is tried: one failure must not leave the rest of a group undone. Throws the first.
  private func each<Item: Sendable>(
    _ items: [Item], _ work: @MainActor (Item) async throws(NtfyError) -> Void
  ) async throws(NtfyError) {
    var failure: NtfyError?
    for item in items {
      do throws(NtfyError) {
        try await work(item)
      } catch {
        failure = failure ?? error
      }
    }
    if let failure { throw failure }
  }

  private func wholeGroup(
    of key: MessageKey, in inbox: any HistoryInbox
  ) async throws(NtfyError) -> [MessageRow] {
    guard let stored = try await inbox.message(topic: key.topic, id: key.id) else { return [] }
    return try await group(of: stored, in: inbox)?.messages ?? []
  }

  /// The group of a message as the whole history has it. The message itself always counts: it is
  /// the one on screen.
  func group(
    of stored: StoredMessage, in inbox: any HistoryInbox
  ) async throws(NtfyError) -> HistoryRow? {
    let key = MessageKey(topic: stored.message.topic, id: stored.message.id)
    var messages = try await neighbours(of: stored, in: inbox)
    if !messages.contains(where: { $0.message.id == key.id && $0.message.topic == key.topic }) {
      messages.append(stored)
    }
    return HistoryRow.rows(of: messages, calendar: calendar, narrowed: isNarrowing)
      .first { $0.holds(key) }
  }

  /// What the view lists of the message's topic: its day, or all of it for an outage, whose Down
  /// and Up can be days apart.
  private func neighbours(
    of stored: StoredMessage, in inbox: any HistoryInbox
  ) async throws(NtfyError) -> [StoredMessage] {
    let topic = stored.message.topic
    if openOnly {
      return try await openList(in: inbox, config: config.loadChecked())
        .filter { $0.message.topic == topic }
    }
    var query = currentQuery(limit: Self.exportPageSize)
    query.topic = topic
    if !stored.message.isOutageReport {
      let day = calendar.startOfDay(for: stored.message.time)
      let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
      query.since = max(query.since ?? day, day)
      query.until = next.addingTimeInterval(-0.001)
    }
    var messages: [StoredMessage] = []
    while true {
      let page = try await inbox.entries(query)
      messages += page
      if page.count < query.limit { return messages }
      query.offset += page.count
    }
  }
}
