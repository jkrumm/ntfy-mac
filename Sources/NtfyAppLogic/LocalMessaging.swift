import Foundation
import NtfyCore

/// The history-and-delivery pair the socket acts on: the same store and the one
/// `DeliveryService` that owns its notifications. It is the same for a configured server and for
/// the local pipeline (no server), so a local message behaves the same either way.
public struct LocalMessaging: Sendable {
  private let history: any HistoryStore & HistoryInbox
  private let delivery: DeliveryService

  public init(history: any HistoryStore & HistoryInbox, delivery: DeliveryService) {
    self.history = history
    self.delivery = delivery
  }

  /// Stores the message and hands it to delivery, which paces it, honours a pause and retries.
  public func post(_ message: NtfyMessage, dismissAfter: TimeInterval?) async throws(NtfyError) {
    try await history.append(message)
    await delivery.deliverLocal(message, dismissAfter: dismissAfter)
  }

  /// Marks every message of the sequence read and acknowledged and takes its notification off
  /// the screen; the history keeps them. A sequence nobody sent is not an error.
  public func clear(topic: String, sequenceID: String) async throws(NtfyError) {
    try await delivery.dismiss(topic: topic, sequenceID: sequenceID)
  }

  /// False when the history does not know the message.
  public func acknowledge(topic: String, id: String) async throws(NtfyError) -> Bool {
    guard try await history.message(topic: topic, id: id) != nil else { return false }
    try await delivery.acknowledge(topic: topic, id: id)
    return true
  }

  /// Acknowledges every unacknowledged message (of one topic, if given) and returns how many. The
  /// first one that cannot be stored ends it.
  public func acknowledgeAll(topic: String?) async throws(NtfyError) -> Int {
    let pending = try await history.unacknowledged(minPriority: .min)
      .filter { topic == nil || $0.message.topic == topic }
    for entry in pending {
      try await delivery.acknowledge(topic: entry.message.topic, id: entry.message.id)
    }
    return pending.count
  }

  /// False when the history does not know the message. Delivery stores the time, so its timer
  /// knows it.
  public func remind(topic: String, id: String, until: Date) async throws(NtfyError) -> Bool {
    guard try await history.message(topic: topic, id: id) != nil else { return false }
    try await delivery.remind(topic: topic, id: id, until: until)
    return true
  }

  /// Removes the message (its whole sequence) from the history and its notification from the
  /// screen. False when the history does not know the message.
  public func delete(topic: String, id: String) async throws(NtfyError) -> Bool {
    try await delivery.delete(topic: topic, id: id)
  }

  /// Removes every message of the topic the same way; returns how many went.
  public func deleteAll(topic: String) async throws(NtfyError) -> Int {
    try await delivery.deleteAll(topic: topic)
  }
}

/// What a running pipeline offers the socket handler and the UI.
public struct PipelineHandles: Sendable {
  public let messages: LocalMessaging
  public let inbox: any HistoryInbox
  /// Signals after every history write made through the pipeline's store.
  public let changes: any HistoryObserving
  public let delivery: DeliveryService
  /// Nil in the local pipeline, which has no stream.
  public let supervisor: StreamSupervisor?
  /// Downloads attachments for the History window's preview.
  public let attachments: any AttachmentFetching
  /// The away digest; nil where there is none (tests, snapshots).
  public let digest: AwayDigestRunner?
  /// Runs a sender's action from the History window, the same way a banner button does; nil where
  /// nothing can run one.
  public let responses: ResponseHandler?

  public init(
    store: any HistoryStore & HistoryInbox & HistoryObserving, delivery: DeliveryService,
    supervisor: StreamSupervisor?, attachments: any AttachmentFetching,
    digest: AwayDigestRunner? = nil, responses: ResponseHandler? = nil
  ) {
    self.responses = responses
    self.digest = digest
    messages = LocalMessaging(history: store, delivery: delivery)
    inbox = store
    changes = store
    self.delivery = delivery
    self.supervisor = supervisor
    self.attachments = attachments
  }
}

/// Where the UI gets the running pipeline from. The app root implements it; the pipeline is
/// rebuilt when the connection settings change, and the UI follows through `rebuilds()`.
public protocol PipelineSource: Sendable {
  /// The running pipeline, nil while none runs (during a rebuild, or before the first start).
  func current() async -> PipelineHandles?
  /// Why no pipeline runs, when that is because the history cannot be opened; it is tried again on
  /// its own. Nil while a pipeline runs, starts or is rebuilt.
  func historyFailure() async -> NtfyError?
  /// The configured server's origin while the saved token is for another one, so nothing is
  /// streamed; nil otherwise.
  func tokenNeeded() async -> String?
  /// One element after each time a pipeline was built or torn down, or could not be built; no
  /// replay, bursts coalesce.
  func rebuilds() -> AsyncStream<Void>
}

extension PipelineSource {
  /// For sources whose history always opens.
  public func historyFailure() async -> NtfyError? { nil }
  /// For sources that hold no token.
  public func tokenNeeded() async -> String? { nil }
}
