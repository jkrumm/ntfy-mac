import Foundation
import NtfyCore
import NtfyTesting
import Testing

/// One timer sleeps until the next thing that has a time; with nothing ahead there is none.
@Suite struct DeliveryWakeTests {
  private let events = ManualSystemEvents()

  private func started(_ config: Config = .withoutTimers) async -> DeliveryRig {
    let rig = DeliveryRig(config: config, presence: events)
    await rig.service.start()
    return rig
  }

  /// A message that was shown before, snoozed for `seconds` through the service.
  private func remind(
    _ id: String, in seconds: TimeInterval, priority: Int = 3, _ rig: DeliveryRig
  ) async throws {
    try await rig.history.append(rig.message(id, priority: priority, age: 600))
    await rig.history.markNotified(topic: "t", id: id, at: rig.clock.now())
    try await rig.service.remind(
      topic: "t", id: id, until: rig.clock.now().addingTimeInterval(seconds))
  }

  @Test func withNothingPendingThereIsNoTimer() async throws {
    let rig = await started()
    await rig.settle()
    #expect(rig.clock.sleeperCount == 0)
    await rig.advance(3600)
    #expect(rig.clock.sleeperCount == 0)
    await rig.service.shutdown()
  }

  @Test func aReminderFiresAtItsTime() async throws {
    let rig = await started()
    try await remind("a", in: 45, rig)
    #expect(await rig.waitForSleepers(1))
    await rig.advance(44)
    #expect(await rig.poster.attempts == 0)
    await rig.advance(1)
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(0))
    await rig.service.shutdown()
  }

  @Test func anEarlierReminderSetLaterFiresFirst() async throws {
    let rig = await started()
    try await remind("late", in: 600, rig)
    try await remind("early", in: 60, rig)
    #expect(await rig.waitForSleepers(1))
    await rig.advance(60)
    #expect(await rig.waitForPosts(1))
    #expect(await rig.poster.postedIDs == ["early"])
    #expect(await rig.waitForSleepers(1))
    await rig.advance(540)
    #expect(await rig.waitForPosts(2))
    await rig.service.shutdown()
  }

  @Test func aReminderSetAgainWhileItsPostWaitsStillFires() async throws {
    let rig = await started()
    try await remind("first", in: 0, rig)
    #expect(await rig.waitForPosts(1))
    // Due, and behind the pacing of the queue.
    try await remind("a", in: 0, rig)
    try await rig.service.remind(topic: "t", id: "a", until: rig.clock.now() + 600)
    await rig.nextSlot(sleepers: 2)
    #expect(await rig.waitForPosts(2))
    await rig.settle()
    await rig.advance(600)
    #expect(await rig.waitForPosts(3))
    #expect(await rig.poster.postedIDs == ["first", "a", "a"])
    await rig.service.shutdown()
  }

  @Test func aReminderSetAgainAfterItWasReadAsDueStillFires() async throws {
    let rig = await started()
    try await remind("first", in: 0, rig)
    #expect(await rig.waitForPosts(1))
    try await remind("a", in: 0, rig)
    let later = rig.clock.now() + 600
    let history = rig.history
    let service = rig.service
    await history.setAfterDueReminders {
      await history.setAfterDueReminders(nil)
      try? await service.remind(topic: "t", id: "a", until: later)
    }
    // The wake reads "a" as due, and it is set again before that read is used.
    events.send(.didWake)
    #expect(await rig.eventually { await history.nextReminder(after: later - 1) == later })
    await rig.settle()
    await rig.nextSlot(sleepers: 2)
    #expect(await rig.waitForPosts(2))
    await rig.settle()
    await rig.advance(600)
    #expect(await rig.waitForPosts(3))
    await rig.service.shutdown()
  }

  @Test func acknowledgingCancelsTheReminder() async throws {
    let rig = await started()
    try await remind("a", in: 45, rig)
    try await rig.service.acknowledge(topic: "t", id: "a")
    #expect(await rig.waitForSleepers(0))
    await rig.advance(60)
    #expect(await rig.poster.attempts == 0)
    await rig.service.shutdown()
  }

  @Test func aPostThatKeepsFailingIsTriedAgainAfterLongerWaits() async throws {
    let rig = await started()
    await rig.poster.failNext(6)
    try await remind("a", in: 0, rig)
    for attempts in 1...3 {
      #expect(await rig.waitForAttempts(attempts))
      if attempts < 3 { await rig.nextSlot() }
    }
    // Only the retry is left on the clock.
    await rig.settle()
    #expect(await rig.waitForSleepers(1))
    await rig.advance(30)
    for attempts in 4...6 {
      #expect(await rig.waitForAttempts(attempts))
      if attempts < 6 { await rig.nextSlot() }
    }
    await rig.settle()
    #expect(await rig.waitForSleepers(1))
    await rig.advance(59)
    #expect(await rig.poster.attempts == 6)
    await rig.advance(1)
    #expect(await rig.waitForPosts(1))
    #expect(await rig.waitForSleepers(0))
    await rig.service.shutdown()
  }

  @Test func aPostThatFailsThreeTimesIsShownThirtySecondsLater() async throws {
    let rig = await started()
    await rig.poster.failNext(3)
    try await remind("a", in: 0, rig)
    for attempts in 1...3 {
      #expect(await rig.waitForAttempts(attempts))
      if attempts < 3 { await rig.nextSlot() }
    }
    await rig.settle()
    #expect(await rig.waitForSleepers(1))
    await rig.advance(30)
    #expect(await rig.waitForPosts(1))
    await rig.service.shutdown()
  }

  @Test(arguments: [SystemEvent.didWake, .clockChanged])
  func aTimeThatPassedUnseenIsShownAtOnce(_ event: SystemEvent) async throws {
    let rig = await started()
    await rig.settle()
    try await remind("a", in: 600, rig)
    #expect(await rig.waitForSleepers(1))
    rig.clock.jump(by: .seconds(700))
    events.send(event)
    #expect(await rig.waitForPosts(1))
    await rig.service.shutdown()
  }

  @Test func aClockSetBackFiresTheReminderOnce() async throws {
    let rig = await started()
    await rig.settle()
    try await remind("a", in: 60, rig)
    rig.clock.jump(by: .seconds(-3600))
    events.send(.clockChanged)
    await rig.settle()
    #expect(await rig.waitForSleepers(1))
    #expect(await rig.poster.attempts == 0)
    await rig.advance(3660)
    #expect(await rig.waitForPosts(1))
    await rig.settle()
    #expect(await rig.poster.attempts == 1)
    #expect(rig.clock.sleeperCount == 0)
    await rig.service.shutdown()
  }

  @Test func aPauseThatEndsInQuietHoursShowsADuePriorityFiveReminder() async throws {
    var config = Config.withoutTimers
    config.quietHours = QuietHours(enabled: true, urgentBypass: true, digest: true)
    let rig = await started(config)
    let end = rig.clock.now().addingTimeInterval(600)
    await rig.config.update { $0.pausedUntil = end }
    await rig.service.recheckHold()
    try await remind("urgent", in: 60, priority: 5, rig)
    await rig.advance(60)
    #expect(await rig.poster.attempts == 0)
    await rig.advance(540)
    #expect(await rig.waitForPosts(1))
    #expect(await rig.poster.postedIDs == ["urgent"])
    await rig.service.shutdown()
  }

  @Test func aWakeDuringTheClearDoesNotPostTheReminderAgain() async throws {
    let rig = await started()
    let history = rig.history
    let events = self.events
    let (reads, readSeen) = AsyncStream<Void>.makeStream()
    await history.setDuringClearReminder {
      await history.setDuringClearReminder(nil)
      await history.setAfterDueReminders { readSeen.yield(()) }
      // The wake reads the shown reminder as due while its clear is still in flight.
      events.send(.didWake)
      var signals = reads.makeAsyncIterator()
      _ = await signals.next()
      await history.setAfterDueReminders(nil)
    }
    try await remind("a", in: 0, rig)
    #expect(await rig.waitForPosts(1))
    await rig.settle()
    await rig.advance(10)
    #expect(await rig.poster.postedIDs == ["a"])
    #expect(await rig.poster.attempts == 1)
    await rig.service.shutdown()
  }

  @Test func aWakeThatReadTheReminderBeforeItsClearCommittedDoesNotPostItAgain() async throws {
    let rig = await started()
    let history = rig.history
    let events = self.events
    let (reads, readSeen) = AsyncStream<Void>.makeStream()
    let (commits, committed) = AsyncStream<Void>.makeStream()
    await history.setDuringClearReminder {
      await history.setDuringClearReminder(nil)
      await history.setAfterDueReminders {
        await history.setAfterDueReminders(nil)
        // The wake's snapshot still lists the reminder as due; the clear commits once it is taken.
        readSeen.yield(())
        var signals = commits.makeAsyncIterator()
        _ = await signals.next()
      }
      events.send(.didWake)
      var signals = reads.makeAsyncIterator()
      _ = await signals.next()
      committed.yield(())
    }
    try await remind("a", in: 0, rig)
    #expect(await rig.waitForPosts(1))
    await rig.settle()
    await rig.advance(10)
    #expect(await rig.poster.postedIDs == ["a"])
    #expect(await rig.poster.attempts == 1)
    await rig.service.shutdown()
  }

  @Test func aReconcileThatCouldNotReadTheHistoryRunsAgain() async throws {
    let rig = await started()
    try await rig.history.append(rig.message("old", age: 20))
    await rig.history.markNotified(topic: "t", id: "old", at: rig.clock.now() - 20)
    await rig.config.save(Config(reAlert: false))
    await rig.poster.setDelivered(["t/old"])
    await rig.history.setReadFailure(.storage("locked"))
    await rig.service.reconcile()
    #expect(await rig.waitForSleepers(1))
    #expect(await rig.poster.removed.isEmpty)
    await rig.history.setReadFailure(nil)
    await rig.advance(30)
    #expect(await rig.eventually { await rig.poster.removed == ["t/old"] })
    await rig.service.shutdown()
  }
}
