import Foundation

/// What the user and the server do to notifications that are queued or shown.
extension DeliveryService {
  /// The user acknowledged the message: its re-alerts and dismissal stop and it is withdrawn.
  /// The write comes first: when it fails this throws and nothing changes, so the notification
  /// stays and repeats.
  public func acknowledge(topic: String, id: String) async throws(NtfyError) {
    let ref = MessageRef(topic: topic, id: id)
    let identifier = await identifier(for: ref)
    if unstoredMessages.contains(where: { $0.ref == ref }) {
      // The history never had it, so what is remembered here is the record.
      acknowledgedUnstored.insert(ref)
      settled.insert(ref)
      forget(ref: ref)
      await recording("acknowledge \(topic)/\(id)") { () async throws(NtfyError) in
        try await inbox.acknowledge(topic: topic, id: id)
      }
    } else {
      try await inbox.acknowledge(topic: topic, id: id)
      forget(ref: ref)
    }
    await poster.remove(identifiers: [identifier])
    await refreshReminders()
  }

  /// The user clicked the notification body: the same as `acknowledge`, which also marks the
  /// message read, so re-alerts stop.
  public func opened(topic: String, id: String) async throws(NtfyError) {
    try await acknowledge(topic: topic, id: id)
  }

  /// The server deleted the sequence (`message_delete`).
  public func withdraw(topic: String, sequenceID: String) async {
    let identifier = "\(topic)/\(sequenceID)"
    forget(identifier: identifier)
    await recording("withdraw \(identifier)") { () async throws(NtfyError) in
      try await history.withdraw(topic: topic, sequenceID: sequenceID)
    }
    await poster.remove(identifiers: [identifier])
    await refreshReminders()
  }

  /// The server cleared the sequence (`message_clear`).
  public func clear(topic: String, sequenceID: String) async {
    let identifier = "\(topic)/\(sequenceID)"
    forget(identifier: identifier)
    await recording("clear \(identifier)") { () async throws(NtfyError) in
      try await history.markCleared(topic: topic, sequenceID: sequenceID)
    }
    await poster.remove(identifiers: [identifier])
    await refreshReminders()
  }

  /// The sender's own `notify --clear`: like the server's `clear`, but the write comes first and
  /// its failure reaches the caller, with the notification left alone. An answer already being
  /// stored is waited for; one pressed from here on comes too late.
  public func dismiss(topic: String, sequenceID: String) async throws(NtfyError) {
    let ref = MessageRef(topic: topic, id: sequenceID)
    questions.closing.insert(ref)
    defer { questions.closing.remove(ref) }
    _ = await questions.answers[ref]?.value
    try await history.markCleared(topic: topic, sequenceID: sequenceID)
    let identifier = "\(topic)/\(sequenceID)"
    forget(identifier: identifier)
    await poster.remove(identifiers: [identifier])
    await refreshReminders()
  }

  /// The user deleted the message (its whole sequence) from the history: the rows are hidden and
  /// its notification, timers and re-alerts are gone. `false` when the history does not know it;
  /// throws, with the notification left alone, when the history cannot be read or written.
  public func delete(topic: String, id: String) async throws(NtfyError) -> Bool {
    guard let stored = try await inbox.message(topic: topic, id: id) else { return false }
    try await hide(topic: topic, sequenceID: stored.message.sequenceID ?? stored.message.id)
    return true
  }

  /// Deletes every message of the topic the way `delete` does one; returns how many went. A failed
  /// write ends it there: what went before stays deleted.
  public func deleteAll(topic: String) async throws(NtfyError) -> Int {
    var sequences: [String] = []
    while true {
      let page = try await inbox.entries(
        HistoryQuery(topic: topic, limit: Self.reconcileLimit, offset: sequences.count))
      sequences += page.map { $0.message.sequenceID ?? $0.message.id }
      if page.count < Self.reconcileLimit { break }
    }
    for sequence in sequences { try await hide(topic: topic, sequenceID: sequence) }
    return sequences.count
  }

  // MARK: Helpers

  /// Withdraws the sequence for the user. The write comes first, so a failure changes nothing.
  private func hide(topic: String, sequenceID: String) async throws(NtfyError) {
    try await history.withdraw(topic: topic, sequenceID: sequenceID)
    let identifier = "\(topic)/\(sequenceID)"
    forget(identifier: identifier)
    await poster.remove(identifiers: [identifier])
    await refreshReminders()
  }

  /// Drops everything pending for one message: queued posts, timers, a post in flight.
  private func forget(ref: MessageRef) {
    queue.removeAll { $0.ref == ref }
    unstoredMessages.removeAll { $0.ref == ref }
    timers.cancel(ref: ref)
    if inFlight?.ref == ref { inFlight?.fate = .withdrawn }
  }

  /// Drops everything pending for one notification, whichever message of it.
  func forget(identifier: String) {
    queue.removeAll { $0.identifier == identifier }
    unstoredMessages.removeAll { $0.notificationIdentifier == identifier }
    timers.cancel(identifier: identifier)
    if inFlight?.identifier == identifier { inFlight?.fate = .withdrawn }
  }

  /// The notification a message is shown under: from a running timer, else from the history
  /// (the sequence id is not part of the callback), else the message id itself.
  private func identifier(for ref: MessageRef) async -> String {
    if let identifier = timers.identifier(for: ref) { return identifier }
    if let unstored = unstoredMessage(ref) { return unstored.notificationIdentifier }
    let fallback = "\(ref.topic)/\(ref.id)"
    do throws(NtfyError) {
      let stored = try await inbox.message(topic: ref.topic, id: ref.id)
      return stored?.message.notificationIdentifier ?? fallback
    } catch {
      log("message \(fallback) not read, assuming its id names the notification: \(error)")
      return fallback
    }
  }

  func recording(
    _ what: String, _ work: () async throws(NtfyError) -> Void
  ) async {
    do throws(NtfyError) {
      try await work()
    } catch {
      log("\(what) not recorded: \(error)")
    }
  }
}
