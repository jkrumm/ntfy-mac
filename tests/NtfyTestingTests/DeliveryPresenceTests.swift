import Foundation
import NtfyCore
import NtfyTesting
import Testing

/// While the displays are dark nobody sees a banner, so a re-alert must not spend its repeats
/// there, and what needs an acknowledgement is posted again when someone is back.
@Suite struct DeliveryPresenceTests {
  private static let config = Config(
    dismiss: [1: 0, 2: 0, 3: 0, 4: 0, 5: 0], reAlertIntervalSeconds: 60, reAlertMaxRepeats: 3)

  /// The re-alert timer.
  private static let sleepers = 1

  private let events = ManualSystemEvents()

  private func rig(_ config: Config = Self.config) async -> DeliveryRig {
    let rig = DeliveryRig(config: config, presence: events)
    await rig.service.start()
    await rig.settle()
    return rig
  }

  private func send(_ event: SystemEvent, _ rig: DeliveryRig) async {
    events.send(event)
    await rig.settle()
  }

  @Test func aReAlertDueWhileAwayIsHeldAndPostedOnReturnWithAFullBudget() async throws {
    let rig = await rig()
    try await rig.receive("u", priority: 5, sequence: "s")
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(Self.sleepers))
    await rig.settle()
    await send(.screensDidSleep, rig)
    // Ten intervals pass; the budget is three.
    await rig.advance(600)
    #expect(await rig.poster.posted.count == 1)
    await send(.screensDidWake, rig)
    #expect(await rig.waitForPosts(2))
    for posts in 3...5 {
      #expect(await rig.waitForSleepers(Self.sleepers))
      await rig.settle()
      await rig.advance(60)
      #expect(await rig.waitForPosts(posts))
    }
    await rig.advance(600)
    #expect(await rig.poster.posted.count == 5)
    await rig.service.shutdown()
  }

  @Test func aMessagePostedWhileAwayIsPostedAgainOnReturnBeforeItsFirstTick() async throws {
    let rig = await rig()
    await send(.screensDidSleep, rig)
    try await rig.receive("u", priority: 5, sequence: "s")
    #expect(await rig.waitForPosts(1))
    await send(.screensDidWake, rig)
    await rig.advance(1.5)
    #expect(await rig.waitForPosts(2))
    #expect(await rig.poster.postedIdentifiers == ["t/s", "t/s"])
    await rig.service.shutdown()
  }

  @Test func theSystemGoingToSleepCountsAsAway() async throws {
    let rig = await rig()
    try await rig.receive("u", priority: 5, sequence: "s")
    #expect(await rig.waitForPosts(1))
    await send(.willSleep, rig)
    await rig.advance(600)
    await send(.didWake, rig)
    #expect(await rig.poster.posted.count == 1)
    await send(.screensDidWake, rig)
    #expect(await rig.waitForPosts(2))
    await rig.service.shutdown()
  }

  @Test func aDarkWakeAloneDoesNotBringAnyoneBack() async throws {
    let rig = await rig()
    try await rig.receive("u", priority: 5, sequence: "s")
    #expect(await rig.waitForPosts(1))
    await send(.screensDidSleep, rig)
    await rig.advance(120)
    await send(.didWake, rig)
    await rig.advance(120)
    #expect(await rig.poster.posted.count == 1)
    await rig.service.shutdown()
  }

  @Test func aMessageAcknowledgedWhileAwayIsNotPostedAgain() async throws {
    let rig = await rig()
    try await rig.receive("u", priority: 5, sequence: "s")
    #expect(await rig.waitForPosts(1))
    await send(.screensDidSleep, rig)
    await rig.advance(120)
    try await rig.service.acknowledge(topic: "t", id: "u")
    await send(.screensDidWake, rig)
    await rig.settle()
    #expect(await rig.poster.posted.count == 1)
    await rig.service.shutdown()
  }

  @Test func aMessageBelowTheReAlertThresholdIsNotPostedAgainOnReturn() async throws {
    let rig = await rig()
    await send(.screensDidSleep, rig)
    try await rig.receive("n", priority: 3)
    #expect(await rig.waitForPosts(1))
    await send(.screensDidWake, rig)
    await rig.settle()
    #expect(await rig.poster.posted.count == 1)
    await rig.service.shutdown()
  }

  @Test func withoutAnyoneAwayTheChainRunsAsBefore() async throws {
    let rig = await rig()
    try await rig.receive("u", priority: 5, sequence: "s")
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(Self.sleepers))
    await rig.settle()
    await rig.advance(60)
    #expect(await rig.waitForPosts(2))
    await send(.screensDidWake, rig)
    await rig.settle()
    #expect(await rig.poster.posted.count == 2)
    await rig.service.shutdown()
  }

  @Test func turningReAlertOffWhileAwayPostsNothingOnReturn() async throws {
    let rig = await rig()
    try await rig.receive("u", priority: 5, sequence: "s")
    #expect(await rig.waitForPosts(1))
    await send(.screensDidSleep, rig)
    await rig.advance(120)
    await rig.config.save(Config(dismiss: [5: 0], reAlert: false))
    await send(.screensDidWake, rig)
    await rig.settle()
    #expect(await rig.poster.posted.count == 1)
    await rig.service.shutdown()
  }
}

private let hour: TimeInterval = 3600

/// A banner's dismiss time counts only while someone could see it. These use the default times:
/// 5 s for priority 2, 8 s for priority 3.
@Suite struct DeliveryHeldDismissTests {
  private let events = ManualSystemEvents()

  private func rig() async -> DeliveryRig {
    let rig = DeliveryRig(config: Config(), presence: events)
    await rig.service.start()
    await rig.settle()
    return rig
  }

  private func send(_ event: SystemEvent, _ rig: DeliveryRig) async {
    events.send(event)
    await rig.settle()
  }

  /// Posts and waits for the auto-dismiss timer.
  private func post(_ id: String, priority: Int = 3, _ rig: DeliveryRig) async throws {
    try await rig.receive(id, priority: priority)
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(1))
    await rig.settle()
  }

  private func shown(_ rig: DeliveryRig) async -> Int {
    await rig.poster.deliveredIdentifiers().count
  }

  private func expectGoneEightSecondsAfterWake(_ rig: DeliveryRig) async {
    await send(.screensDidWake, rig)
    #expect(await rig.waitForSleepers(1))
    await rig.advance(7)
    #expect(await shown(rig) == 1)
    await rig.advance(1)
    #expect(await rig.eventually { await shown(rig) == 0 })
    await rig.service.shutdown()
  }

  @Test func aBannerPostedInTheDarkStaysUntilTheDisplaysWake() async throws {
    let rig = await rig()
    await send(.screensDidSleep, rig)
    try await post("m", rig)
    await rig.advance(hour)
    #expect(await shown(rig) == 1)
    await expectGoneEightSecondsAfterWake(rig)
  }

  @Test func aBannerWhoseDisplayWentDarkBeforeItsTimeWasUpStays() async throws {
    let rig = await rig()
    try await post("m", rig)
    await rig.advance(3)
    await send(.screensDidSleep, rig)
    await rig.advance(hour)
    #expect(await shown(rig) == 1)
    await expectGoneEightSecondsAfterWake(rig)
  }

  @Test func aReconcileInTheDarkKeepsAHeldBanner() async throws {
    let rig = await rig()
    await send(.screensDidSleep, rig)
    try await post("m", rig)
    await rig.advance(600)
    await rig.service.reconcile()
    await rig.settle()
    #expect(await shown(rig) == 1)
    await expectGoneEightSecondsAfterWake(rig)
  }

  @Test func aLaunchInTheDarkKeepsAnOverdueBanner() async throws {
    let dark = ManualSystemEvents(displaysAsleep: true)
    let rig = DeliveryRig(config: .withoutTimers, presence: dark)
    try await rig.receive("m")
    #expect(await rig.waitForPosts(1))
    await rig.advance(hour)
    await rig.config.save(Config())
    await rig.service.start()
    await rig.service.reconcile()
    await rig.settle()
    #expect(await shown(rig) == 1)
    await rig.service.shutdown()
  }

  @Test func aTimerResumedPartWayGetsTheFullTimeAfterTheDark() async throws {
    let rig = DeliveryRig(config: .withoutTimers, presence: events)
    try await rig.receive("m")
    #expect(await rig.waitForPosts(1))
    await rig.advance(5)
    await rig.config.save(Config())
    await rig.service.start()
    await rig.service.reconcile()
    #expect(await rig.waitForSleepers(1))
    await rig.settle()
    await send(.screensDidSleep, rig)
    await rig.advance(hour)
    #expect(await shown(rig) == 1)
    await expectGoneEightSecondsAfterWake(rig)
  }

  @Test func aLowPriorityBannerGoesOnTimeInTheDark() async throws {
    let rig = await rig()
    await send(.screensDidSleep, rig)
    try await post("m", priority: 2, rig)
    await rig.advance(5)
    #expect(await rig.eventually { await shown(rig) == 0 })
    await rig.service.shutdown()
  }

  @Test func aHeldBannerAcknowledgedInTheDarkStaysGone() async throws {
    let rig = await rig()
    await send(.screensDidSleep, rig)
    try await post("m", rig)
    await rig.advance(hour)
    try await rig.service.acknowledge(topic: "t", id: "m")
    #expect(await shown(rig) == 0)
    await send(.screensDidWake, rig)
    await rig.advance(hour)
    #expect(await shown(rig) == 0)
    #expect(await rig.poster.posted.count == 1)
    await rig.service.shutdown()
  }
}

/// A catch-up after a long absence must still show what has to be acknowledged.
@Suite struct DeliveryUrgentCatchUpTests {
  private static let config = Config(
    dismiss: [1: 0, 2: 0, 3: 0, 4: 0, 5: 0], reAlertIntervalSeconds: 60, reAlertMaxRepeats: 3)

  @Test func anUrgentMessageIsNotSilencedByTheAgeOfTheBatch() async throws {
    let rig = DeliveryRig(config: Self.config)
    let urgent = rig.message("u", priority: 5, age: 20 * hour)
    let old = rig.message("old", age: 40 * hour)
    for message in [old, urgent] { try await rig.history.append(message) }
    await rig.service.announceMissed([old, urgent])
    #expect(await rig.waitForPosts(1))
    #expect(await rig.poster.postedIDs == ["u"])
    await rig.settle()
    #expect(await rig.poster.summaries.isEmpty)
    #expect(await rig.history.unnotified(limit: 10, offset: 0).isEmpty)
    await rig.service.shutdown()
  }

  @Test func theRestOfTheBatchStillFollowsItsAge() async throws {
    let rig = DeliveryRig(config: Self.config)
    let urgent = rig.message("u", priority: 5, age: 20 * hour)
    let others = (0..<2).map { rig.message("m\($0)", age: 3 * hour) }
    for message in [urgent] + others { try await rig.history.append(message) }
    await rig.service.announceMissed([urgent] + others)
    #expect(await rig.waitForPosts(1))
    // Both sleep before the clock moves: the pacing sleep and the urgent message's re-alert timer.
    let clock = rig.clock
    #expect(await finishes { await clock.waitForSleepers(atLeast: 2) })
    await rig.advance(1.5)
    let poster = rig.poster
    #expect(await finishes { await poster.waitForSummaries(atLeast: 1) })
    #expect(await rig.poster.summaries == [.init(count: 2, oldestTopic: "t")])
    #expect(await rig.poster.postedIDs == ["u"])
    await rig.service.shutdown()
  }

  @Test func anUrgentMessageStartsItsReAlertChain() async throws {
    let rig = DeliveryRig(config: Self.config)
    let urgent = rig.message("u", priority: 5, age: 5 * hour)
    try await rig.history.append(urgent)
    await rig.service.announceMissed([urgent])
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(1))
    await rig.settle()
    await rig.advance(60)
    #expect(await rig.waitForPosts(2))
    await rig.service.shutdown()
  }

  @Test func anUrgentMessageOlderThanAdayStaysQuiet() async throws {
    let rig = DeliveryRig(config: Self.config)
    let urgent = rig.message("u", priority: 5, age: 30 * hour)
    try await rig.history.append(urgent)
    await rig.service.announceMissed([urgent])
    await rig.settle()
    #expect(await rig.poster.attempts == 0)
    await rig.service.shutdown()
  }

  @Test func withReAlertOffNothingIsMustAcknowledge() async throws {
    let rig = DeliveryRig(config: Config(reAlert: false))
    let urgent = rig.message("u", priority: 5, age: 20 * hour)
    try await rig.history.append(urgent)
    await rig.service.announceMissed([urgent])
    await rig.settle()
    #expect(await rig.poster.attempts == 0)
    await rig.service.shutdown()
  }
}
