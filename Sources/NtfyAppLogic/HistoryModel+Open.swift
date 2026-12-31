import Foundation
import NtfyCore

/// The Open view: the messages of everything that is still open, as `Glance` groups them.
extension HistoryModel {
  /// Newest first, whatever the filters say.
  func openMessages(
    in inbox: any HistoryInbox, config: Config
  ) async throws(NtfyError) -> [StoredMessage] {
    let now = clock.now()
    let glance = try await Glance.load(inbox, config: config, since: now, now: now)
    return (glance.open + glance.older).flatMap(\.messages).sorted {
      ($0.message.time, $0.message.id) > ($1.message.time, $1.message.id)
    }
  }

  /// What the view lists: the open messages the search and the filters match. The store decides
  /// what matches, so Open searches like every other view.
  func openList(
    in inbox: any HistoryInbox, config: Config
  ) async throws(NtfyError) -> [StoredMessage] {
    let open = try await openMessages(in: inbox, config: config)
    guard isNarrowing, let oldest = open.last?.message.time else { return open }
    var query = currentQuery(limit: Self.exportPageSize)
    query.since = max(query.since ?? oldest, oldest)
    var matching: Set<MessageKey> = []
    while true {
      let page = try await inbox.entries(query)
      matching.formUnion(page.map { MessageKey(topic: $0.message.topic, id: $0.message.id) })
      if page.count < query.limit { break }
      query.offset += page.count
    }
    return open.filter {
      matching.contains(MessageKey(topic: $0.message.topic, id: $0.message.id))
    }
  }
}

extension AcknowledgePolicy {
  /// "Clear" settles what needs an acknowledgement and what holds a group open, which starts at
  /// high priority whatever the configured minimum is.
  var clearThreshold: Priority { min(minPriority, .high) }
}
