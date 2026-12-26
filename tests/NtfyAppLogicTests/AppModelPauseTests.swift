import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

@MainActor @Suite struct AppModelPauseTests {
  @Test func pauseStoresTheEndInTheConfigAndResumeClearsIt() async {
    let rig = ModelRig()
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })

    await rig.model.pause(.duration(30 * 60))
    let end = rig.pipeline.clock.now().addingTimeInterval(30 * 60)
    #expect(rig.model.pausedUntil == end)
    #expect(await rig.pipeline.config.load().pausedUntil == end)
    #expect(!rig.model.isPausedIndefinitely)

    await rig.model.resume()
    #expect(rig.model.pausedUntil == nil)
    #expect(await rig.pipeline.config.load().pausedUntil == nil)
    rig.model.stop()
  }

  @Test func resumeAfterAMeetingThatEndedShowsOneMeetingSummary() async {
    let meeting = ManualMeetingState(.active(.app("Zoom")))
    var config = Config(pausedUntil: PauseWindow.indefinite)
    config.meeting = MeetingSettings(mode: .pause)
    let rig = ModelRig(pipeline: PipelineFixture(config: config, meeting: meeting))
    let (delivery, poster) = (rig.pipeline.delivery, rig.pipeline.poster)
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })
    await rig.pipeline.seed(["a", "b"])
    for message in await rig.pipeline.history.unnotified(limit: 10, offset: 0) {
      await delivery.deliver(message)
    }
    await settle()
    meeting.set(.inactive)

    await rig.model.resume()
    for _ in 0..<4 {
      await settle()
      rig.pipeline.clock.advance(by: .seconds(1.5))
    }
    await settle()
    #expect(await poster.summaries == [.init(count: 2, oldestTopic: "alerts", cause: .meeting)])
    #expect(await poster.posted.isEmpty)
    rig.model.stop()
    await delivery.shutdown()
  }

  /// Lets every runnable task run.
  private func settle() async {
    for _ in 0..<3000 { await Task.yield() }
  }

  @Test func pausingIndefinitelyUsesTheFarFutureDate() async {
    let rig = ModelRig()
    rig.model.start()
    await rig.model.pause(.indefinitely)
    #expect(rig.model.pausedUntil == PauseWindow.indefinite)
    #expect(rig.model.isPausedIndefinitely)
    rig.model.stop()
  }

  @Test func aPauseWrittenByTheCLIIsPickedUpFromTheConfigSignal() async {
    let rig = ModelRig()
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })
    let end = rig.pipeline.clock.now().addingTimeInterval(3600)
    await rig.pipeline.config.update { $0.pausedUntil = end }
    rig.configChanges.fire()
    #expect(await rig.eventually { rig.model.pausedUntil == end })
    rig.model.stop()
  }

  @Test func aPauseThatEndedReadsAsNotPaused() async {
    let past = FakeClock().now().addingTimeInterval(-60)
    let rig = ModelRig(pipeline: PipelineFixture(config: Config(pausedUntil: past)))
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })
    await rig.model.refresh()
    #expect(rig.model.pausedUntil == nil)
    rig.model.stop()
  }

  @Test func aTimedPauseEndsByItself() async {
    let rig = ModelRig()
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })
    await rig.model.pause(.duration(600))
    #expect(rig.model.pausedUntil != nil)
    #expect(await rig.eventually { rig.pipeline.clock.sleeperCount > 0 })
    rig.pipeline.clock.advance(by: .seconds(601))
    #expect(await rig.eventually { rig.model.pausedUntil == nil })
    rig.model.stop()
  }

  @Test func untilMorningIsTheNextEightOClock() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    func date(_ hour: Int, day: Int = 10) -> Date {
      calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))
        ?? .distantPast
    }
    #expect(PauseChoice.untilMorning.end(from: date(22), calendar: calendar) == date(8, day: 11))
    #expect(PauseChoice.untilMorning.end(from: date(8), calendar: calendar) == date(8, day: 11))
    #expect(PauseChoice.untilMorning.end(from: date(3), calendar: calendar) == date(8))
  }

  @Test func untilMorningFollowsTheWallClockAcrossADaylightSavingChange() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
    func date(_ hour: Int, day: Int) -> Date {
      calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))
        ?? .distantPast
    }
    // Clocks go forward on 29 March 2026: the night of 28 to 29 is 23 hours long.
    let end = PauseChoice.untilMorning.end(from: date(22, day: 28), calendar: calendar)
    #expect(end == date(8, day: 29))
    #expect(end.timeIntervalSince(date(22, day: 28)) == 9 * 3600)
    let next = PauseChoice.untilMorning.end(from: date(9, day: 29), calendar: calendar)
    #expect(next == date(8, day: 30))
    #expect(next.timeIntervalSince(date(9, day: 29)) == 23 * 3600)
  }
}
