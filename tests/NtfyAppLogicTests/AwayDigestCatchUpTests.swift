import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Synchronization
import Testing

/// A connection status the test sets. A subscriber gets the current one first, as from
/// `StreamSupervisor.status`.
private final class ManualStatus: Sendable {
  private struct State {
    var current = ConnectionStatus.connected
    var subscribers: [AsyncStream<ConnectionStatus>.Continuation] = []
  }

  private let state = Mutex(State())

  func stream() -> AsyncStream<ConnectionStatus> {
    AsyncStream { continuation in
      state.withLock {
        continuation.yield($0.current)
        $0.subscribers.append(continuation)
      }
    }
  }

  func set(_ status: ConnectionStatus) {
    state.withLock {
      $0.current = status
      for subscriber in $0.subscribers { subscriber.yield(status) }
    }
  }
}

/// The digest after a return, with a server connection that has to catch up first.
@Suite struct AwayDigestCatchUpTests {
  private let status = ManualStatus()
  private let rig: DigestRig

  init() {
    rig = DigestRig(status: { [status] in status.stream() })
  }

  private var titles: [String] {
    get async { await rig.poster.digests.map(\.title) }
  }

  private func waits() async -> Bool { await eventually { rig.clock.sleeperCount == 1 } }

  private func reachLimit() { rig.clock.advance(by: AwayDigestRunner.catchUpLimit) }

  private func settle() async {
    for _ in 0..<3000 { await Task.yield() }
  }

  @Test func messagesStoredAfterTheReturnAreInTheDigest() async {
    await rig.absence(away: 20, messages: 1)
    #expect(await waits())
    status.set(.connecting)
    await rig.arrive("late1")
    await rig.arrive("late2")
    await settle()
    #expect(await titles.isEmpty)
    status.set(.connected)
    #expect(await eventually { await titles == ["While you were away · 3 messages"] })
  }

  @Test func aReturnWithoutAReconnectPostsAtTheLimit() async {
    await rig.absence(away: 20, returning: .screensDidWake)
    #expect(await waits())
    await settle()
    #expect(await titles.isEmpty)
    reachLimit()
    #expect(await eventually { await titles == ["While you were away · 3 messages"] })
  }

  @Test(arguments: [ConnectionStatus.connecting, .offline, .paused])
  func theLimitWithoutAConnectionLeavesTheWindowForTheNextReturn(at limit: ConnectionStatus) async {
    await rig.absence(away: 20)
    #expect(await waits())
    status.set(limit)
    reachLimit()
    await settle()
    #expect(await titles.isEmpty)
    await rig.runner.windowOpened()
    #expect(await titles.isEmpty)

    await rig.arrive("late1")
    await rig.arrive("late2")
    await rig.runner.process(.screenLocked)
    rig.minutes(20)
    await rig.runner.process(.screenUnlocked)
    #expect(await waits())
    status.set(.connected)
    #expect(await eventually { await titles == ["While you were away · 5 messages"] })
  }

  @Test func aLookWhileConnectedCounts() async {
    rig.minutes(1)
    for index in 0..<3 { await rig.arrive("m\(index)") }
    rig.minutes(20)
    await rig.runner.windowOpened()
    #expect(await titles == ["While you were away · 3 messages"])
  }

  @Test func aMessageStillQueuedIsCountedOnce() async {
    await rig.absence(away: 20, messages: 2)
    #expect(await waits())
    await rig.queue("queued")
    rig.clock.advance(by: .seconds(1))
    status.set(.connected)
    #expect(await eventually { await titles == ["While you were away · 3 messages"] })

    rig.minutes(1)
    await rig.history.markNotified(topic: "ci", id: "queued", at: rig.clock.now())
    for index in 0..<3 { await rig.arrive("next\(index)") }
    await rig.runner.process(.screenLocked)
    rig.minutes(20)
    await rig.runner.process(.screenUnlocked)
    status.set(.connected)
    #expect(await eventually { await titles.count == 2 })
    #expect(await titles.last == "While you were away · 3 messages")
  }

  @Test func openingTheMenuDuringTheWaitGivesOneDigestWithTheLateMessages() async {
    await rig.absence(away: 20)
    #expect(await waits())
    await rig.runner.windowOpened()
    #expect(await titles.isEmpty)
    await rig.arrive("late")
    status.set(.connected)
    #expect(await eventually { await titles == ["While you were away · 4 messages"] })
    await rig.runner.windowOpened()
    await settle()
    #expect(await titles.count == 1)
  }

  @Test func stoppingDuringTheWaitPostsNothing() async {
    await rig.absence(away: 20)
    #expect(await waits())
    await rig.runner.stop()
    #expect(rig.clock.sleeperCount == 0)
    reachLimit()
    await settle()
    #expect(await titles.isEmpty)
  }

  @Test func aLockDuringTheWaitStartsTheNextAbsenceWhenItHappens() async {
    await rig.runner.start()
    await rig.absence(away: 20)
    #expect(await waits())
    let reads = rig.clock.nowReads
    rig.events.send(.screenLocked)
    #expect(await eventually { rig.clock.nowReads > reads })
    reachLimit()
    #expect(await eventually { await titles.count == 1 })
    // 15 minutes after the lock, but only 14.5 after the digest.
    rig.clock.advance(by: .seconds(15 * 60) - AwayDigestRunner.catchUpLimit)
    for index in 0..<3 { await rig.arrive("next\(index)") }
    rig.events.send(.screenUnlocked)
    #expect(await waits())
    status.set(.connected)
    #expect(await eventually { await titles.count == 2 })
    await rig.runner.stop()
  }

  @Test func theHoldAndTheConfigAreReadAfterTheWait() async {
    await rig.absence(away: 20)
    #expect(await waits())
    await rig.config.update { $0.pausedUntil = rig.clock.now().addingTimeInterval(3600) }
    status.set(.connected)
    await settle()
    #expect(await titles.isEmpty)

    await rig.config.update { $0.pausedUntil = nil }
    await rig.runner.process(.screenLocked)
    rig.minutes(20)
    await rig.runner.process(.screenUnlocked)
    await rig.config.update { $0.summary.enabled = false }
    status.set(.connected)
    await settle()
    #expect(await titles.isEmpty)
  }
}
