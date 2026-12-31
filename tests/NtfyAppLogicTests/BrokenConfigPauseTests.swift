import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyIPC
import NtfyTesting
import Testing

/// With a broken config file the menu and the status answer say what delivery does: the pause of
/// the last good config still holds.
@MainActor @Suite struct BrokenConfigPauseTests {
  @Test func theMenuStillSaysPausedAndPresenting() async throws {
    let clock = FakeClock()
    var config = Config(pausedUntil: PauseWindow.indefinite)
    config.meeting.presentingUntil = clock.now().addingTimeInterval(600)
    let rig = ModelRig(pipeline: PipelineFixture(config: config))
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })
    await rig.model.refresh()

    await rig.pipeline.config.breakFile()
    await rig.model.refresh()

    #expect(rig.model.pausedUntil == PauseWindow.indefinite)
    #expect(rig.model.isPresentingOverride)
    rig.model.stop()
  }

  @Test func aTimedPauseStaysShownUntilItsEndAndClearsOnce() async throws {
    let end = FakeClock().now().addingTimeInterval(600)
    let rig = ModelRig(pipeline: PipelineFixture(config: Config(pausedUntil: end)))
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })
    await rig.model.refresh()

    await rig.pipeline.config.breakFile()
    await rig.pipeline.seed(["a"])
    await rig.model.refresh()
    #expect(rig.model.pausedUntil == end)
    #expect(rig.model.recent.map(\.key.id) == ["a"])

    // The end of the pause, and the glance load the new message asked for.
    #expect(await rig.eventually { rig.pipeline.clock.sleeperCount == 2 })
    rig.pipeline.clock.advance(by: .seconds(601))
    #expect(await rig.eventually { rig.model.pausedUntil == nil })
    for _ in 0..<3000 { await Task.yield() }
    #expect(rig.pipeline.clock.sleeperCount == 0)
    rig.model.stop()
  }

  @Test func statusAndNotifyStillSayPaused() async throws {
    let end = FakeClock().now().addingTimeInterval(600)
    var config = Config(pausedUntil: end)
    config.meeting.presentingUntil = end
    let rig = HandlerRig(config: config)
    // Delivery has read the file while it was good, as it does when a pipeline starts.
    await rig.service.recheckHold()
    await rig.config.breakFile()

    let status = await rig.send(Request(id: "1", command: .status))
    #expect(status.result?.status?.pausedUntil == end)
    #expect(status.result?.status?.meeting?.presenting == true)

    let notify = await rig.notify(NotifyPayload(body: "hello"))
    #expect(notify.result?.notify?.posted == false)
    #expect(await rig.poster.posted.isEmpty)
    await rig.service.shutdown()
  }
}
