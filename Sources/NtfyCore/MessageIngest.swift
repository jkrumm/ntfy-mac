import Foundation

/// Takes messages off the wire: store, then hand to delivery, then move the resume cursor.
///
/// History never loses a message: the cursor only moves past what is stored, and a failed store
/// is fetched again. A replay finds a stored message as a duplicate and does not deliver it
/// again; if the process died before it was shown, `DeliveryService.reconcile` picks it up from
/// the history's `unnotified` rows on the next boot.
public struct MessageIngest: Sendable {
  private let history: any HistoryStore
  private let delivery: any Delivering
  private let cursor: any CursorStore
  private let log: @Sendable (String) -> Void

  public init(
    history: any HistoryStore, delivery: any Delivering, cursor: any CursorStore,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.history = history
    self.delivery = delivery
    self.cursor = cursor
    self.log = log
  }

  /// A message from the live stream. A store failure is thrown and leaves the cursor where it
  /// was, so the next connection fetches the message again. A cursor failure is logged and
  /// ignored; delivery cannot fail from here.
  public func ingest(_ message: NtfyMessage) async throws(NtfyError) {
    if try await history.append(message) {
      await delivery.deliver(message)
    }
    await advanceCursor(to: message.id)
  }

  /// A batch fetched after an absence. Only messages not stored yet are announced; how (each,
  /// one summary, or not at all) is up to the delivery layer.
  ///
  /// A delete or clear applies at its place in the stream: the earlier messages of its sequence are
  /// not announced. The server repeats it on every poll until a newer message moves the cursor, and
  /// it touches every stored row of the sequence, so one that a later message of the batch
  /// supersedes is not passed on: it would hide that message.
  /// - Returns: the id to resume from, or `nil` for a batch without messages.
  public func ingestCatchUp(_ events: [StreamEvent]) async throws(NtfyError) -> String? {
    let lastMessage = Self.lastMessagePositions(in: events)
    let forward = delivery.eventSink()
    var fresh: [NtfyMessage] = []
    var newest: NtfyMessage?
    var failure: NtfyError?
    batch: for (position, event) in events.enumerated() {
      switch event {
      case .message(let message):
        do throws(NtfyError) {
          if try await history.append(message) { fresh.append(message) }
        } catch {
          failure = error
          break batch
        }
        newest = Self.newer(newest, message)
      case .messageDelete(let topic, let sequenceID), .messageClear(let topic, let sequenceID):
        let identifier = "\(topic)/\(sequenceID)"
        fresh.removeAll { $0.notificationIdentifier == identifier }
        if let last = lastMessage[identifier], last > position { continue }
        // Through the delivery layer, never the store alone: only it also drops the queued post,
        // stops the re-alerts and removes the notification on screen.
        await forward(event)
      case .open, .keepalive, .pollRequest:
        break
      }
    }
    if !fresh.isEmpty { await delivery.announceMissed(fresh) }
    if let failure { throw failure }
    guard let newest else { return nil }
    await advanceCursor(to: newest.id)
    return newest.id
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
