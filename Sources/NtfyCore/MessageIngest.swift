import Foundation

/// Takes messages off the wire: store, then hand to delivery, then move the resume cursor.
///
/// History never loses a message: the cursor only moves past what is stored, and a failed store
/// is fetched again. A replay finds a stored message as a duplicate and does not deliver it
/// again; if the process died before it was shown, `DeliveryService.reconcile` picks it up from
/// the history's `unnotified` rows on the next boot.
///
/// A message that cannot be stored is still handed to delivery, once: this actor remembers what it
/// handed over (`RecentRefs`, in memory). When a later fetch stores such a message, delivery is
/// told with `stored` instead of being handed a new one.
public actor MessageIngest {
  private let history: any HistoryStore
  private let delivery: any Delivering
  private let cursor: any CursorStore
  private let log: @Sendable (String) -> Void
  private let onStored: StoredMessagesSink
  private var handedOver = RecentRefs()

  public init(
    history: any HistoryStore, delivery: any Delivering, cursor: any CursorStore,
    log: @escaping @Sendable (String) -> Void = { _ in },
    onStored: @escaping StoredMessagesSink = { _ in }
  ) {
    self.history = history
    self.delivery = delivery
    self.cursor = cursor
    self.log = log
    self.onStored = onStored
  }

  /// A message from the live stream. A store failure is thrown after the message was handed to
  /// delivery and leaves the cursor where it was, so the next connection fetches the message
  /// again. A cursor failure is logged and ignored; delivery cannot fail from here.
  public func ingest(_ message: NtfyMessage) async throws(NtfyError) {
    let isKnown = handedOver.contains(message.ref)
    do throws(NtfyError) {
      if try await history.append(message) {
        handedOver.insert(message.ref)
        await onStored([message])
        if isKnown {
          await delivery.stored([message])
        } else {
          await delivery.deliver(message)
        }
      }
    } catch {
      // A cancelled write says nothing about the history; the next connection fetches it again.
      if !isKnown, !Task.isCancelled {
        handedOver.insert(message.ref)
        log("message not stored, shown anyway: \(error)")
        await delivery.unstored([message])
        await delivery.deliver(message)
      }
      throw error
    }
    await advanceCursor(to: message.id)
  }

  /// A batch fetched after an absence. Only messages not stored yet are announced; how (each,
  /// one summary, or not at all) is up to the delivery layer.
  ///
  /// After the first message that cannot be stored nothing more of the batch is written, so the
  /// history keeps the order of the stream, but the rest is announced all the same: while the
  /// history keeps failing, every new message arrives through here. Then the failure is thrown.
  ///
  /// A delete or clear applies at its place in the stream: the earlier messages of its sequence are
  /// not announced. The server repeats it on every poll until a newer message moves the cursor, and
  /// it touches every stored row of the sequence, so one that a later message of the batch
  /// supersedes is not passed on: it would hide that message.
  /// - Returns: the id to resume from, or `nil` for a batch without messages.
  public func ingestCatchUp(_ events: [StreamEvent]) async throws(NtfyError) -> String? {
    let lastMessage = Self.lastMessagePositions(in: events)
    let forward = delivery.eventSink()
    var batch = Batch()
    for (position, event) in events.enumerated() {
      switch event {
      case .message(let message):
        await take(message, into: &batch)
      case .messageDelete(let topic, let sequenceID), .messageClear(let topic, let sequenceID):
        let identifier = "\(topic)/\(sequenceID)"
        batch.drop(identifier)
        if let last = lastMessage[identifier], last > position { continue }
        // Through the delivery layer, never the store alone: only it also drops the queued post,
        // stops the re-alerts and removes the notification on screen.
        await forward(event)
      case .open, .keepalive, .pollRequest:
        break
      }
      if batch.isCancelled { break }
    }
    await handOver(batch)
    if let failure = batch.failure { throw failure }
    guard let newest = batch.newest else { return nil }
    await advanceCursor(to: newest.id)
    return newest.id
  }

  /// What a catch-up has come to so far.
  private struct Batch {
    /// Not handed over before.
    var fresh: [NtfyMessage] = []
    /// The part of `fresh` that is not in the history.
    var unstored: [NtfyMessage] = []
    /// Handed over earlier, stored only now.
    var storedLate: [NtfyMessage] = []
    var newest: NtfyMessage?
    /// Stored for the first time by this batch.
    var appended: [NtfyMessage] = []
    /// The first store failure; nothing is written after it.
    var failure: NtfyError?
    /// The write was cancelled, which says nothing about the history: the rest is fetched again.
    var isCancelled = false

    mutating func drop(_ identifier: String) {
      fresh.removeAll { $0.notificationIdentifier == identifier }
      unstored.removeAll { $0.notificationIdentifier == identifier }
      storedLate.removeAll { $0.notificationIdentifier == identifier }
    }
  }

  private func take(_ message: NtfyMessage, into batch: inout Batch) async {
    let isKnown = handedOver.contains(message.ref)
    if batch.failure == nil {
      do throws(NtfyError) {
        if try await history.append(message) {
          batch.appended.append(message)
          if isKnown { batch.storedLate.append(message) } else { batch.fresh.append(message) }
        }
        batch.newest = Self.newer(batch.newest, message)
        return
      } catch {
        batch.failure = error
        batch.isCancelled = Task.isCancelled
        if batch.isCancelled { return }
        log("message not stored, the rest of the batch is shown anyway: \(error)")
      }
    }
    guard !isKnown else { return }
    batch.fresh.append(message)
    batch.unstored.append(message)
  }

  private func handOver(_ batch: Batch) async {
    for message in batch.fresh { handedOver.insert(message.ref) }
    if !batch.appended.isEmpty { await onStored(batch.appended) }
    if !batch.storedLate.isEmpty { await delivery.stored(batch.storedLate) }
    if !batch.unstored.isEmpty { await delivery.unstored(batch.unstored) }
    if !batch.fresh.isEmpty { await delivery.announceMissed(batch.fresh) }
  }

  /// Where the last message of each notification stands in the batch.
  private static func lastMessagePositions(in events: [StreamEvent]) -> [String: Int] {
    var positions: [String: Int] = [:]
    for (position, event) in events.enumerated() {
      if case .message(let message) = event {
        positions[message.notificationIdentifier] = position
      }
    }
    return positions
  }

  private static func newer(_ best: NtfyMessage?, _ next: NtfyMessage) -> NtfyMessage {
    guard let best else { return next }
    return next.time >= best.time ? next : best
  }

  private func advanceCursor(to id: String) async {
    do throws(NtfyError) {
      try await cursor.save(id)
    } catch {
      log("cursor not saved: \(error)")
    }
  }
}
