import Foundation
import NtfyCore
import NtfyTesting
import Testing

/// A newer version that is announced without its own notification still replaces the old one.
@Suite struct DeliverySupersededTests {
  private static let config = Config(
    dismiss: [1: 0, 2: 0, 3: 0, 4: 0, 5: 0], reAlert: true, reAlertIntervalSeconds: 60,
    reAlertMaxRepeats: 3)

  @Test(arguments: [2.0, 13.0])
  func anUnshownUpdateRemovesTheNotificationAndItsReAlerts(hoursOld: Double) async throws {
    let rig = try await showUrgent()
    let update = rig.message("v2", sequence: "s", age: hoursOld * 3600)
    try await rig.history.append(update)
    await rig.service.announceMissed([update])
    #expect(await rig.poster.removed == ["t/s"])
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["v0"])
    let unnotified = await rig.history.unnotified(limit: 10, offset: 0)
    #expect(unnotified.isEmpty)
    await rig.service.shutdown()
  }

  @Test func aSuppressedUpdateRemovesTheNotificationAndItsReAlerts() async throws {
    let rig = try await showUrgent()
    var muted = Self.config
    muted.topicSettings = ["t": TopicSettings(mute: true)]
    await rig.config.save(muted)
    let update = rig.message("v2", sequence: "s")
    try await rig.history.append(update)
    await rig.service.announceMissed([update])
    #expect(await rig.poster.removed == ["t/s"])
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["v0"])
    await rig.service.shutdown()
  }

  @Test func aSuppressedLiveUpdateRemovesTheNotificationAndItsReAlerts() async throws {
    let rig = try await showUrgent()
    var muted = Self.config
    muted.topicSettings = ["t": TopicSettings(mute: true)]
    await rig.config.save(muted)
    try await rig.receive("v1", sequence: "s")
    await rig.advance(1.5)
    #expect(await rig.poster.removed == ["t/s"])
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["v0"])
    let unnotified = await rig.history.unnotified(limit: 10, offset: 0)
    #expect(unnotified.isEmpty)
    await rig.service.shutdown()
  }

  @Test func aNewerVersionDeliveredWhileASuppressedOneIsDiscardedStays() async throws {
    var config = Self.config
    config.topicSettings = ["t": TopicSettings(minPriority: 3)]
    let rig = DeliveryRig(config: config)
    let lowered = rig.message("v1", priority: 1, sequence: "s")
    let newer = rig.message("v2", priority: 5, sequence: "s")
    for message in [lowered, newer] { try await rig.history.append(message) }
    let service = rig.service
    await rig.history.setBeforeMessage { id in
      if id == "v1" { await service.deliver(newer) }
    }
    await rig.service.deliver(lowered)
    #expect(await rig.waitForPosts(1))
    #expect(await rig.poster.postedIDs == ["v2"])
    #expect(await rig.poster.removed.isEmpty)
    await rig.service.shutdown()
  }

  @Test func anOldVersionDoesNotRetireANewerUrgentOneOfTheSameBatch() async throws {
    let rig = DeliveryRig(config: Self.config)
    let old = rig.message("v1", sequence: "s", age: 2 * 3600)
    let urgent = rig.message("v2", priority: 5, sequence: "s")
    for message in [old, urgent] { try await rig.history.append(message) }
    await rig.service.announceMissed([old, urgent])
    #expect(await rig.waitForPosts(1))
    #expect(await rig.poster.postedIDs.first == "v2")
    #expect(await rig.poster.removed.isEmpty)
    await rig.service.shutdown()
  }

  @Test func anOlderVersionAnnouncedAloneLeavesTheNewerNotification() async throws {
    let rig = DeliveryRig(config: Self.config)
    let old = rig.message("v1", sequence: "s", age: 2 * 3600)
    try await rig.history.append(old)
    try await rig.receive("v2", priority: 5, sequence: "s")
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(1))
    await rig.service.announceMissed([old])
    #expect(await rig.poster.removed.isEmpty)
    #expect(await rig.waitForSleepers(1))
    await rig.service.shutdown()
  }

  @Test func aNewerVersionDeliveredDuringTheHistoryReadStays() async throws {
    let rig = DeliveryRig(config: Self.config)
    let old = rig.message("v1", sequence: "s", age: 2 * 3600)
    try await rig.history.append(old)
    let newer = rig.message("v2", priority: 5, sequence: "s")
    let service = rig.service
    await rig.history.setBeforeMessage { id in
      if id == "v1" { await service.deliver(newer) }
    }
    await rig.service.announceMissed([old])
    #expect(await rig.waitForPosts(1))
    #expect(await rig.poster.postedIDs.first == "v2")
    #expect(await rig.poster.removed.isEmpty)
    await rig.service.shutdown()
  }

  @Test func aSuppressedUpdateAlsoRetiresTheOlderVersionOfItsBatch() async throws {
    var config = Self.config
    config.topicSettings = ["t": TopicSettings(minPriority: 3)]
    let rig = DeliveryRig(config: config)
    try await rig.occupyTheSlot()
    let urgent = rig.message("v1", priority: 5, sequence: "s", age: 2 * 3600)
    let lowered = rig.message("v2", priority: 1, sequence: "s")
    for message in [urgent, lowered] { try await rig.history.append(message) }
    await rig.service.announceMissed([urgent, lowered])
    await rig.advance(600)
    #expect(await rig.poster.postedIDs == ["blocker"])
    await rig.service.shutdown()
  }

  @Test func aReplayedBatchRemovesNothing() async throws {
    let rig = try await showUrgent()
    let ingest = MessageIngest(
      history: rig.history, delivery: rig.service, cursor: InMemoryCursorStore())
    let shown = rig.message("v0", priority: 5, sequence: "s", age: 14 * 3600)
    _ = try await ingest.ingestCatchUp([.message(shown)])
    #expect(await rig.poster.removed.isEmpty)
    #expect(await rig.waitForSleepers(1))
    await rig.service.shutdown()
  }

  private func showUrgent() async throws -> DeliveryRig {
    let rig = DeliveryRig(config: Self.config)
    // Sent before the gap, so every update in these tests is newer.
    let shown = rig.message("v0", priority: 5, sequence: "s", age: 14 * 3600)
    try await rig.history.append(shown)
    await rig.service.deliver(shown)
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(1))
    return rig
  }
}
