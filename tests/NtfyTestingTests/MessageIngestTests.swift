import Foundation
import NtfyCore
import NtfyTesting
import Synchronization
import Testing

private let clock = FakeClock()
private let hour: TimeInterval = 3600

private func message(_ id: String, topic: String = "t", age: TimeInterval = 0) -> NtfyMessage {
  NtfyMessage(id: id, topic: topic, time: clock.now().addingTimeInterval(-age), body: "b")
}

extension MessageIngest {
  fileprivate func ingestCatchUp(_ messages: [NtfyMessage]) async throws(NtfyError) -> String? {
    try await ingestCatchUp(messages.map(StreamEvent.message))
  }
}

private struct Parts {
  let history = InMemoryHistoryStore()
  let recorder = RecordingDelivery()
  let cursor: InMemoryCursorStore

  init(cursor: String? = nil) {
    self.cursor = InMemoryCursorStore(cursor)
  }

  var ingest: MessageIngest { ingest(delivering: recorder) }

  func ingest(delivering delivery: any Delivering) -> MessageIngest {
    MessageIngest(history: history, delivery: delivery, cursor: cursor)
  }

  /// A real delivery service whose poster always fails.
  func failingService() -> DeliveryService {
    DeliveryService(
      poster: RecordingNotificationPoster(failingWith: .permissionDenied), history: history,
      inbox: history, config: InMemoryConfigStore(), clock: clock)
  }
}

@Suite struct LiveIngestTests {
  @Test func storesDeliversAndThenMovesTheCursor() async throws {
    let parts = Parts()
    try await parts.ingest.ingest(message("1"))
    #expect(try await parts.history.newestMessages(5).map(\.id) == ["1"])
    #expect(await parts.recorder.delivered.map(\.id) == ["1"])
    #expect(await parts.cursor.load() == "1")
  }

  @Test func onStoredSeesEachMessageTheHistoryTookOnce() async throws {
    let parts = Parts()
    let seen = Mutex<[String]>([])
    let ingest = MessageIngest(
      history: parts.history, delivery: parts.recorder, cursor: parts.cursor,
      onStored: { stored in seen.withLock { $0 += stored.map(\.id) } })
    try await ingest.ingest(message("1"))
    try await ingest.ingest(message("1"))
    _ = try await ingest.ingestCatchUp([message("1"), message("2"), message("3")])
    await parts.history.setAppendFailure(.storage("disk full"))
    await #expect(throws: NtfyError.storage("disk full")) {
      try await ingest.ingest(message("4"))
    }
    #expect(seen.withLock { $0 } == ["1", "2", "3"])
  }

  @Test func aDuplicateIsNotDeliveredAgain() async throws {
    let parts = Parts()
    try await parts.ingest.ingest(message("1"))
    try await parts.ingest.ingest(message("1"))
    #expect(await parts.recorder.delivered.count == 1)
  }

  @Test func aStoreFailureThrowsLeavesTheCursorAndDeliversTheMessage() async throws {
    let parts = Parts(cursor: "old")
    await parts.history.setAppendFailure(.storage("disk full"))
    await #expect(throws: NtfyError.storage("disk full")) {
      try await parts.ingest.ingest(message("1"))
    }
    #expect(await parts.cursor.load() == "old")
    #expect(await parts.recorder.delivered.map(\.id) == ["1"])
  }

  @Test func aFailingPosterDoesNotBlockTheCursor() async throws {
    let parts = Parts()
    let service = parts.failingService()
    try await parts.ingest(delivering: service).ingest(message("1"))
    #expect(await parts.cursor.load() == "1")
    #expect(try await parts.history.newestMessages(5).count == 1)
    await service.shutdown()
  }

  @Test func aCursorFailureIsIgnored() async throws {
    let parts = Parts()
    await parts.cursor.setSaveFailure(.storage("readonly"))
    try await parts.ingest.ingest(message("1"))
    #expect(await parts.recorder.delivered.count == 1)
  }
}

@Suite struct CatchUpIngestTests {
  @Test func theNewMessagesAreStoredAndAnnouncedAsOneBatch() async throws {
    let parts = Parts()
    let batch = [message("1", age: 30 * 60), message("2", age: 10 * 60)]
    let cursor = try await parts.ingest.ingestCatchUp(batch)
    #expect(await parts.recorder.announced.map { $0.map(\.id) } == [["1", "2"]])
    #expect(await parts.recorder.delivered.isEmpty)
    #expect(try await parts.history.newestMessages(5).count == 2)
    #expect(cursor == "2")
    #expect(await parts.cursor.load() == "2")
  }

  @Test func messagesAlreadyKnownAreLeftOutOfTheBatch() async throws {
    let parts = Parts()
    let old = message("old", age: 5 * hour)
    try await parts.history.append(old)
    let fresh = message("new", age: 10 * 60)
    _ = try await parts.ingest.ingestCatchUp([old, fresh])
    #expect(await parts.recorder.announced.map { $0.map(\.id) } == [["new"]])
  }

  @Test func aBatchOfOnlyKnownMessagesAnnouncesNothing() async throws {
    let parts = Parts()
    let known = message("1", age: 60)
    try await parts.history.append(known)
    _ = try await parts.ingest.ingestCatchUp([known])
    #expect(await parts.recorder.announced.isEmpty)
  }

  @Test func theCursorIsTheNewestMessageOfTheBatch() async throws {
    let parts = Parts()
    let batch = [message("b", age: 20 * 60), message("c", age: 5 * 60), message("a", age: 40 * 60)]
    #expect(try await parts.ingest.ingestCatchUp(batch) == "c")
  }

  @Test func anEmptyBatchChangesNothing() async throws {
    let parts = Parts(cursor: "keep")
    #expect(try await parts.ingest.ingestCatchUp([StreamEvent]()) == nil)
    #expect(await parts.cursor.load() == "keep")
    #expect(await parts.recorder.announced.isEmpty)
  }

  @Test func aStoreFailureKeepsTheCursorAnnouncesTheWholeBatchAndDoesNotRepeatItOnRetry()
    async throws
  {
    let parts = Parts(cursor: "old")
    let ingest = parts.ingest
    let batch = [message("1", age: 60), message("2", age: 30)]
    await parts.history.setAppendFailure(.storage("io"), afterSuccesses: 1)
    await #expect(throws: NtfyError.storage("io")) {
      try await ingest.ingestCatchUp(batch)
    }
    #expect(await parts.cursor.load() == "old")
    #expect(await parts.recorder.announced.map { $0.map(\.id) } == [["1", "2"]])
    #expect(try await parts.history.newestMessages(5).map(\.id) == ["1"])

    await parts.history.setAppendFailure(nil)
    #expect(try await ingest.ingestCatchUp(batch) == "2")
    #expect(await parts.recorder.announced.map { $0.map(\.id) } == [["1", "2"]])
    #expect(await parts.recorder.storedLate.map(\.id) == ["2"])
    #expect(await parts.cursor.load() == "2")
  }

  @Test func aFailingPosterStillMovesTheCursor() async throws {
    let parts = Parts()
    let service = parts.failingService()
    let id = try await parts.ingest(delivering: service).ingestCatchUp([message("1", age: 60)])
    #expect(id == "1")
    #expect(await parts.cursor.load() == "1")
    await service.shutdown()
  }
}

/// Deletes and clears in the poll, through the real delivery service.
@Suite struct CatchUpWithdrawalTests {
  private func ingest(_ rig: DeliveryRig) -> MessageIngest {
    MessageIngest(
      history: rig.history, delivery: rig.service, cursor: InMemoryCursorStore("c0"))
  }

  @Test func aMessageDeletedInTheGapIsNotAnnounced() async throws {
    let rig = DeliveryRig()
    let id = try await ingest(rig).ingestCatchUp([
      .message(rig.message("gone", age: 60)), .messageDelete(topic: "t", sequenceID: "gone"),
      .message(rig.message("other", age: 30)),
    ])
    #expect(id == "other")
    #expect(await rig.waitForPosts(1))
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["other"])
    #expect(try await rig.history.newestMessages(5).map(\.id) == ["other"])
    await rig.service.shutdown()
  }

  @Test func aMessageClearedInTheGapIsReadAndNotAnnounced() async throws {
    let rig = DeliveryRig()
    _ = try await ingest(rig).ingestCatchUp([
      .message(rig.message("seen", sequence: "s", age: 60)),
      .messageClear(topic: "t", sequenceID: "s"),
    ])
    await rig.advance(600)
    #expect(await rig.poster.posted.isEmpty)
    let stored = try await rig.history.message(topic: "t", id: "seen")
    #expect(stored?.isRead == true)
    #expect(stored?.isAcknowledged == true)
    await rig.service.shutdown()
  }

  @Test func aClearInTheGapSettlesAnUrgentMessageShownBefore() async throws {
    var config = Config.withoutTimers
    config.reAlert = true
    let rig = DeliveryRig(config: config)
    try await rig.receive("urgent", priority: 5)
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(1))

    _ = try await ingest(rig).ingestCatchUp([
      .messageClear(topic: "t", sequenceID: "urgent"), .message(rig.message("newer")),
    ])
    #expect(await rig.poster.removed == ["t/urgent"])
    #expect(try await rig.history.message(topic: "t", id: "urgent")?.isRead == true)
    await rig.advance(3600)
    #expect(await rig.poster.postedIDs == ["urgent", "newer"])
    await rig.service.shutdown()
  }

  @Test func aMessageSentAgainAfterItsDeleteSurvivesARepeatedBatch() async throws {
    let rig = DeliveryRig()
    let batch: [StreamEvent] = [
      .message(rig.message("v1", sequence: "s", age: 60)),
      .messageDelete(topic: "t", sequenceID: "s"),
      .message(rig.message("v2", sequence: "s", age: 30)),
    ]
    for _ in 0..<2 {
      _ = try await ingest(rig).ingestCatchUp(batch)
      #expect(await rig.waitForPosts(1))
      await rig.advance(600)
      #expect(await rig.poster.postedIDs == ["v2"])
      #expect(await rig.poster.removed.isEmpty)
      let visible = try await rig.history.entries(HistoryQuery())
      #expect(visible.map(\.message.id) == ["v2"])
      #expect(visible.first?.isRead == false)
    }
    await rig.service.shutdown()
  }
}
