import Foundation
import NtfyCore
import NtfyTesting
import Testing

private let diskFull = NtfyError.storage("disk full")

/// A history that cannot store: what arrives is shown once, through the real delivery service.
@Suite struct UnstoredMessageTests {
  private let rig = DeliveryRig()
  private let cursor = InMemoryCursorStore("c0")
  private let ingest: MessageIngest

  init() {
    ingest = MessageIngest(history: rig.history, delivery: rig.service, cursor: cursor)
  }

  private func fetch(_ messages: [NtfyMessage]) async throws(NtfyError) {
    _ = try await ingest.ingestCatchUp(messages.map(StreamEvent.message))
  }

  @Test func aLiveMessageIsShownOnceAndNotAgainAfterTheHistoryHeals() async throws {
    let message = rig.message("m1")
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) { try await ingest.ingest(message) }
    #expect(await rig.waitForPosts(1))
    await #expect(throws: diskFull) { try await fetch([message]) }
    #expect(await cursor.load() == "c0")

    await rig.history.setAppendFailure(nil)
    try await fetch([message])
    #expect(await cursor.load() == "m1")
    // Recorded as shown, so neither the end of a pause nor the next launch shows it again.
    #expect(await rig.history.unnotified(limit: 5, offset: 0).isEmpty)
    await rig.service.reconcile()
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["m1"])
    await rig.service.shutdown()
  }

  @Test func newMessagesKeepArrivingWhileTheHistoryKeepsFailing() async throws {
    let first = rig.message("m1")
    let second = rig.message("m2")
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) { try await fetch([first]) }
    await #expect(throws: diskFull) { try await fetch([first, second]) }
    #expect(await rig.waitForPosts(1))
    await rig.nextSlot()
    #expect(await rig.waitForPosts(2))
    #expect(await rig.poster.postedIDs == ["m1", "m2"])
    await rig.service.shutdown()
  }

  @Test func aMessageHeldBackWhileUnstoredIsShownAfterTheHold() async throws {
    await rig.config.update { $0.pausedUntil = PauseWindow.indefinite }
    let message = rig.message("m1")
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) { try await ingest.ingest(message) }
    await rig.settle()
    await rig.history.setAppendFailure(nil)
    await rig.config.update { $0.pausedUntil = nil }
    try await fetch([message])
    #expect(await rig.waitForPosts(1))
    #expect(await rig.poster.postedIDs == ["m1"])
    await rig.service.shutdown()
  }

  @Test func aHeldMessageIsShownWhenTheHoldEndsWhileTheHistoryStillFails() async throws {
    await rig.config.update { $0.pausedUntil = PauseWindow.indefinite }
    let message = rig.message("m1")
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) { try await ingest.ingest(message) }
    await rig.settle()
    #expect(await rig.poster.posted.isEmpty)
    await rig.config.update { $0.pausedUntil = nil }
    await rig.service.recheckHold()
    #expect(await rig.waitForPosts(1))

    await rig.history.setAppendFailure(nil)
    try await fetch([message])
    await rig.service.reconcile()
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["m1"])
    await rig.service.shutdown()
  }

  @Test func messagesInAQueuedSummaryAreNotSummarisedAgainWhenStored() async throws {
    try await rig.occupyTheSlot()
    let batch = (1...10).map { rig.message("m\($0)", age: 5 * 3600) }
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) { try await fetch(batch) }
    #expect(await rig.poster.summaries.isEmpty)
    await rig.history.setAppendFailure(nil)
    try await fetch(batch)
    await rig.nextSlot()
    #expect(await rig.eventually { await rig.poster.summaries.count == 1 })
    await rig.advance(600)
    #expect(await rig.poster.summaries.map(\.count) == [10])
    #expect(await rig.poster.postedIDs == ["blocker"])
    #expect(await rig.history.unnotified(limit: 20, offset: 0).isEmpty)
    await rig.service.shutdown()
  }

  @Test func anUnstoredMessageCanBeAcknowledgedAndStaysSoOnceStored() async throws {
    await rig.config.update { $0.reAlert = true }
    let handler = ResponseHandler(
      delivery: rig.service, inbox: rig.history, config: rig.config,
      opener: RecordingLinkOpener(), clipboard: RecordingClipboard(),
      presenter: RecordingHistoryPresenter(),
      confirmer: ScriptedActionConfirmer(answer: true), runner: RecordingHTTPActionRunner())
    let message = rig.message("m1", priority: 5, sequence: "s")
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) { try await ingest.ingest(message) }
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(1))
    let outcome = await handler.handle(
      NotificationResponse(ref: MessageRef(topic: "t", id: "m1"), kind: .body))
    #expect(outcome == .completed)
    #expect(await rig.poster.removed.contains("t/s"))

    await rig.history.setAppendFailure(nil)
    try await fetch([message])
    #expect(try await rig.history.message(topic: "t", id: "m1")?.isAcknowledged == true)
    await rig.service.reconcile()
    await rig.advance(3600)
    #expect(await rig.poster.postedIDs == ["m1"])
    await rig.service.shutdown()
  }

  @Test func anAcknowledgementCountsWhileASummaryStillCoversTheMessage() async throws {
    try await rig.occupyTheSlot()
    let batch = [rig.message("m1", age: 5 * 3600), rig.message("m2", age: 5 * 3600)]
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) { try await fetch(batch) }
    try await rig.service.acknowledge(topic: "t", id: "m1")
    await rig.history.setAppendFailure(nil)
    try await fetch(batch)
    #expect(try await rig.history.message(topic: "t", id: "m1")?.isAcknowledged == true)
    #expect(try await rig.history.message(topic: "t", id: "m2")?.isAcknowledged == false)
    await rig.service.shutdown()
  }

  @Test func anOlderVersionStoredLateDoesNotReplaceTheNewerNotification() async throws {
    let old = rig.message("v1", sequence: "s", age: 5)
    let new = rig.message("v2", sequence: "s")
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) { try await fetch([old, new]) }
    #expect(await rig.waitForPosts(1))
    await rig.history.setAppendFailure(nil)
    try await fetch([old, new])
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["v2"])
    await rig.service.shutdown()
  }

  @Test func aMessageDeletedAfterTheFailureIsNotAnnounced() async throws {
    await rig.history.setAppendFailure(diskFull)
    await #expect(throws: diskFull) {
      try await ingest.ingestCatchUp([
        .message(rig.message("gone")), .messageDelete(topic: "t", sequenceID: "gone"),
        .message(rig.message("kept")),
      ])
    }
    #expect(await rig.waitForPosts(1))
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["kept"])
    await rig.service.shutdown()
  }
}
