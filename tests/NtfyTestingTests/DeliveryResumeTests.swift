import Foundation
import NtfyCore
import NtfyTesting
import Testing

/// What `recheckHold` does once a manual pause was cleared, as the menu and the config watcher call
/// it. The rig's clock starts at 22:13 UTC, inside a default 22:00-07:00 window.
@Suite struct DeliveryResumeTests {
  private let zoom = MeetingState.active(.app("Zoom"))

  /// Paused until further notice.
  private func rig(
    quiet: Bool = true, bypass: Bool = true, meeting: ManualMeetingState? = nil
  ) -> DeliveryRig {
    var config = Config.withoutTimers
    config.pausedUntil = PauseWindow.indefinite
    config.quietHours = QuietHours(enabled: quiet, urgentBypass: bypass)
    if meeting != nil { config.meeting = MeetingSettings(mode: .pause, urgentBypass: bypass) }
    return DeliveryRig(config: config, meeting: meeting)
  }

  private func clearPause(_ rig: DeliveryRig) async {
    await rig.settle()
    #expect(await rig.poster.attempts == 0)
    await rig.config.update { $0.pausedUntil = nil }
  }

  /// Lets everything queued go out: the pacing puts 1.5 s between two posts.
  private func drain(_ rig: DeliveryRig) async {
    await rig.settle()
    for _ in 0..<4 { await rig.advance(1.5) }
  }

  @Test func insideQuietHoursOnlyWhatTheyLetThroughIsShown() async throws {
    let rig = rig()
    try await rig.receive("calm", priority: 4)
    try await rig.receive("urgent", priority: 5)
    let local = rig.message("l1", topic: "local")
    try await rig.history.append(local)
    await rig.service.deliverLocal(local, dismissAfter: nil)
    await clearPause(rig)

    await rig.service.recheckHold()
    await drain(rig)
    #expect(await rig.poster.postedIDs == ["urgent", "l1"])
    #expect(await rig.poster.summaries.isEmpty)
    #expect(await rig.history.unnotified(limit: 10, offset: 0).map(\.id) == ["calm"])

    await rig.advance(rig.untilMorning + 1)
    await drain(rig)
    #expect(await rig.poster.summaries == [.init(count: 1, oldestTopic: "t")])
    #expect(await rig.poster.posted.count == 2)
    await rig.service.shutdown()
  }

  @Test func aSecondRecheckHandsNothingOverAgain() async throws {
    let rig = rig()
    try await rig.receive("urgent", priority: 5)
    await clearPause(rig)
    await rig.poster.failNext(3)
    await rig.service.recheckHold()
    await drain(rig)
    #expect(await rig.poster.attempts == 3)

    await rig.service.recheckHold()
    await rig.service.start()
    await rig.advance(31)
    await drain(rig)
    #expect(await rig.poster.attempts == 3)
    await rig.service.shutdown()
  }

  @Test func withoutTheBypassEverythingWaitsForTheEndOfTheWindow() async throws {
    let rig = rig(bypass: false)
    try await rig.receive("urgent", priority: 5)
    await clearPause(rig)
    await rig.service.recheckHold()
    await drain(rig)
    #expect(await rig.poster.attempts == 0)
    await rig.service.shutdown()
  }

  @Test func anUrgentMessageOlderThanADayWaitsForTheEndOfTheWindow() async throws {
    let rig = rig()
    let old = rig.message("old", priority: 5, age: 25 * 3600)
    try await rig.history.append(old)
    await rig.service.deliver(old)
    await clearPause(rig)
    await rig.service.recheckHold()
    await drain(rig)
    #expect(await rig.poster.attempts == 0)
    await rig.service.shutdown()
  }

  @Test func duringAMeetingOnlyWhatItLetsThroughIsShown() async throws {
    let meeting = ManualMeetingState(zoom)
    let rig = rig(quiet: false, meeting: meeting)
    try await rig.receive("calm")
    try await rig.receive("urgent", priority: 5)
    await clearPause(rig)
    await rig.service.recheckHold()
    await drain(rig)
    #expect(await rig.poster.postedIDs == ["urgent"])

    meeting.set(.inactive)
    await rig.service.recheckHold()
    await drain(rig)
    #expect(await rig.poster.summaries == [.init(count: 1, oldestTopic: "t", cause: .meeting)])
    #expect(await rig.poster.posted.count == 1)
    await rig.service.shutdown()
  }

  @Test func outsideAnyOtherHoldEverythingIsShownOnce() async throws {
    let rig = rig(quiet: false)
    try await rig.receive("a")
    try await rig.receive("b")
    await clearPause(rig)
    await rig.service.recheckHold()
    await rig.service.recheckHold()
    await drain(rig)
    #expect(await rig.poster.postedIDs == ["a", "b"])
    #expect(await rig.poster.attempts == 2)
    await rig.service.shutdown()
  }
}
