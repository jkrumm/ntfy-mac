import NtfyAppLogic
import NtfyTesting
import Synchronization
import Testing

@Suite struct ReloadRetryTests {
  private final class Fires: Sendable {
    private let total = Mutex(0)
    var count: Int { total.withLock { $0 } }
    func add() { total.withLock { $0 += 1 } }
  }

  private let clock = FakeClock()
  private let fires = Fires()
  private let retry: ReloadRetry

  init() {
    retry = ReloadRetry(clock: clock) { [fires] in fires.add() }
  }

  private func sleeping() async -> Bool {
    await eventually { clock.sleeperCount == 1 }
  }

  /// Lets the running delay end one tick early, then on time.
  private func expectFire(after delay: Duration, number: Int) async {
    #expect(await sleeping())
    clock.advance(by: delay - .seconds(1))
    #expect(clock.sleeperCount == 1)
    #expect(fires.count == number - 1)
    clock.advance(by: .seconds(1))
    #expect(await eventually { fires.count == number })
  }

  @Test func nothingIsAskedForBeforeAReadFailed() async {
    await retry.unlocked()
    await retry.succeeded()
    #expect(clock.sleeperCount == 0)
    #expect(fires.count == 0)
  }

  @Test func backsOffAndEndsAfterFiveTries() async {
    for (index, delay) in ReloadRetry.defaultDelays.enumerated() {
      await retry.failed()
      await expectFire(after: delay, number: index + 1)
    }
    await retry.failed()
    #expect(clock.sleeperCount == 0)
    #expect(ReloadRetry.defaultDelays.count == 5)
    #expect(ReloadRetry.defaultDelays == ReloadRetry.defaultDelays.sorted())

    await retry.unlocked()
    #expect(fires.count == 6)
  }

  @Test func aSteadyIntervalGoesOnAfterTheLastDelay() async {
    let delays = ReloadRetry.defaultDelays + [.seconds(300), .seconds(300)]
    for (index, delay) in delays.enumerated() {
      await retry.failed(thenEvery: .seconds(300))
      await expectFire(after: delay, number: index + 1)
    }
  }

  @Test func aSecondFailureKeepsTheRunningDelay() async {
    await retry.failed()
    #expect(await sleeping())
    await retry.failed()
    await expectFire(after: .seconds(2), number: 1)
    #expect(clock.sleeperCount == 0)
  }

  @Test func successCancelsAndStartsOver() async {
    await retry.failed()
    await expectFire(after: .seconds(2), number: 1)
    await retry.failed()
    #expect(await sleeping())
    await retry.succeeded()
    #expect(await eventually { clock.sleeperCount == 0 })
    await retry.unlocked()
    #expect(fires.count == 1)
    await retry.failed()
    await expectFire(after: .seconds(2), number: 2)
  }

  @Test func stopEndsTheRetry() async {
    await retry.failed()
    #expect(await sleeping())
    await retry.stop()
    #expect(await eventually { clock.sleeperCount == 0 })
    await retry.failed()
    await retry.unlocked()
    #expect(clock.sleeperCount == 0)
    #expect(fires.count == 0)
  }
}
