import Foundation
import NtfyCore
import Testing

private let start = Date(timeIntervalSince1970: 1_700_000_000)
private let active = SummarySettings(enabled: true, endpoint: "https://x.example.com")

private func later(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

@Suite struct ReturnPolicyTests {
  private var policy = ReturnPolicy()

  private mutating func send(
    _ event: SystemEvent, at minutes: Double, settings: SummarySettings = active
  ) -> Date? {
    policy.handle(event, now: later(minutes), settings: settings)
  }

  @Test mutating func withALockOnlyTheUnlockGivesOneDue() {
    #expect(send(.screenLocked, at: 1) == nil)
    #expect(send(.screensDidWake, at: 30) == nil)
    #expect(send(.screensDidSleep, at: 31) == nil)
    #expect(send(.screenUnlocked, at: 70) == later(1))
    #expect(send(.screensDidWake, at: 71) == nil)
    #expect(send(.screenUnlocked, at: 140) == nil)
  }

  @Test mutating func aLockAfterTheDisplaysSleptStillWaitsForTheUnlock() {
    _ = send(.screensDidSleep, at: 1)
    _ = send(.screenLocked, at: 2)
    #expect(send(.screensDidWake, at: 70) == nil)
    #expect(send(.screenUnlocked, at: 71) == later(1))
  }

  @Test mutating func withoutALockAWakeIsEnough() {
    _ = send(.screensDidSleep, at: 1)
    #expect(send(.screensDidWake, at: 62) == later(1))
  }

  @Test mutating func exactlyTheThresholdCounts() {
    _ = send(.willSleep, at: 1)
    #expect(send(.screensDidWake, at: 61) == later(1))
    _ = send(.willSleep, at: 70)
    #expect(send(.screensDidWake, at: 129.9) == nil)
  }

  @Test mutating func aDarkWakeAloneIsNotAReturn() {
    _ = send(.willSleep, at: 1)
    #expect(send(.didWake, at: 90) == nil)
    #expect(send(.pathChanged(online: true), at: 91) == nil)
  }

  @Test mutating func aWindowOpenOnlyEndsTheAbsence() {
    _ = send(.screenLocked, at: 1)
    #expect(policy.isLongAbsence(now: later(90), settings: active))
    policy.windowOpened(now: later(90))
    #expect(!policy.isLongAbsence(now: later(90), settings: active))
    #expect(send(.screenUnlocked, at: 91) == nil)
    // The missed unlock is over, so a wake is enough again.
    _ = send(.screensDidSleep, at: 100)
    #expect(send(.screensDidWake, at: 170) == later(100))
  }

  @Test mutating func anUnlockRightAfterAKeptWindowStillReturns() {
    _ = send(.screenLocked, at: 1)
    policy.windowOpened(now: later(70))
    #expect(send(.screenUnlocked, at: 70.1) == later(1))
  }

  @Test mutating func aWakeRightAfterAWindowOpenIsNotDue() {
    _ = send(.screensDidSleep, at: 1)
    policy.windowOpened(now: later(70))
    #expect(send(.screensDidWake, at: 70.1) == nil)
  }

  @Test mutating func theThresholdComesFromTheCurrentSettings() {
    var short = active
    short.minAwayMinutes = 2
    _ = send(.screenLocked, at: 1, settings: short)
    #expect(send(.screenUnlocked, at: 4, settings: short) == later(1))
  }

  @Test mutating func aHugeThresholdIsCappedInsteadOfOverflowing() {
    var huge = active
    huge.minAwayMinutes = .max
    #expect(huge.minAwayMinutes == SummarySettings.minAwayMinutesRange.upperBound)
    _ = send(.screenLocked, at: 1, settings: huge)
    #expect(send(.screenUnlocked, at: 90, settings: huge) == nil)
  }

  @Test mutating func aDisabledDigestIsNeverDue() {
    _ = send(.screenLocked, at: 1, settings: SummarySettings())
    #expect(send(.screenUnlocked, at: 90, settings: SummarySettings()) == nil)
  }
}
