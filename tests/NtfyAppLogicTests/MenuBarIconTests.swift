import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// The bell's signs: a number only for what is new and open, and one sign when nothing arrives.
@MainActor @Suite struct MenuBarIconTests {
  private func started(_ rig: ModelRig) async {
    rig.model.start()
    #expect(await rig.eventually { rig.model.glance != nil })
  }

  /// Stores a message and lets the model's collected load run.
  private func arrive(
    _ rig: ModelRig, _ id: String, title: String? = nil, priority: Priority = .high,
    topic: String = "alerts"
  ) async throws {
    let sleepers = rig.pipeline.clock.sleeperCount
    try await rig.pipeline.history.append(
      rig.pipeline.message(id, topic: topic, title: title, priority: priority))
    #expect(await rig.eventually { rig.pipeline.clock.sleeperCount > sleepers })
    rig.pipeline.clock.advance(by: .seconds(1))
    #expect(await rig.eventually { rig.pipeline.clock.sleeperCount == sleepers })
  }

  @Test func aThousandUnreadInAMutedTopicGiveAPlainBell() async {
    let config = Config(topicSettings: ["noise": TopicSettings(mute: true)])
    let rig = ModelRig(pipeline: PipelineFixture(config: config))
    for index in 0..<1000 {
      _ = try? await rig.pipeline.history.append(
        rig.pipeline.message("m\(index)", topic: "noise", priority: .max))
    }
    await started(rig)
    #expect(rig.model.menuBarIcon == .idle)
    #expect(rig.model.badgeText == nil)
    rig.model.stop()
  }

  @Test func theMenuClearsTheNumberAndAnotherWindowDoesNot() async throws {
    let rig = ModelRig()
    await started(rig)
    try await arrive(rig, "a")
    #expect(await rig.eventually { rig.model.badgeText == "1" })
    #expect(rig.model.menuBarIcon == .unread)
    // Settings and the rest report nothing to the model; only these two are looks.
    await rig.model.refreshPermission()
    await rig.model.refresh()
    #expect(rig.model.badgeText == "1")
    await rig.model.menuOpened()
    #expect(rig.model.menuBarIcon == .idle)
    #expect(rig.model.badgeText == nil)
    rig.model.stop()
  }

  @Test func theHistoryWindowClearsItToo() async throws {
    let rig = ModelRig()
    await started(rig)
    try await arrive(rig, "a")
    #expect(await rig.eventually { rig.model.badgeText == "1" })
    await rig.model.historyOpened()
    #expect(rig.model.menuBarIcon == .idle)
    rig.model.stop()
  }

  @Test func aRecoveredOutageGivesNoNumber() async throws {
    let rig = ModelRig()
    await started(rig)
    try await arrive(rig, "d", title: "shop Down [Uptime-Kuma]", priority: .max)
    try await arrive(rig, "u", title: "shop Up [Uptime-Kuma]", priority: .default)
    #expect(rig.model.glance?.recovered.count == 1)
    #expect(rig.model.badgeText == nil)
    #expect(rig.model.menuBarIcon == .idle)
    rig.model.stop()
  }

  @Test func tenOpenGiveNinePlus() async {
    let rig = ModelRig()
    for name in ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"] {
      _ = try? await rig.pipeline.history.append(
        rig.pipeline.message(name, title: "Alert \(name)", priority: .high))
    }
    await started(rig)
    #expect(rig.model.badgeText == "9+")
    rig.model.stop()
  }

  @Test func aLowRepeatOfAHighGroupIsStillNews() async throws {
    let rig = ModelRig()
    let history = rig.pipeline.history
    try await history.append(
      rig.pipeline.message("a1", age: 60, title: "Disk 1", priority: .high))
    await started(rig)
    await rig.model.menuOpened()
    await history.markRead(topic: "alerts", id: "a1")
    rig.pipeline.clock.advance(by: .seconds(5))
    try await history.append(rig.pipeline.message("a2", title: "Disk 2", priority: .low))
    await rig.model.loadGlance()
    #expect(rig.model.menuBarIcon == .unread)
    rig.model.stop()
  }

  @Test func severalChangesWithinASecondLoadOnce() async throws {
    let rig = ModelRig()
    await started(rig)
    let history = rig.pipeline.history
    let loads = await history.unacknowledgedReadCount
    for id in ["a", "b", "c"] {
      try await history.append(rig.pipeline.message(id, priority: .high))
    }
    #expect(await rig.eventually { rig.model.recent.count == 3 })
    #expect(await rig.eventually { rig.pipeline.clock.sleeperCount == 1 })
    rig.pipeline.clock.advance(by: .seconds(1))
    #expect(await rig.eventually { rig.model.glance?.open.count == 3 })
    #expect(await history.unacknowledgedReadCount == loads + 1)
    rig.model.stop()
  }

  @Test func retriesKeepTheBellUntilTwoMinutes() async {
    let rig = ModelRig(pipeline: PipelineFixture(withServer: true))
    await started(rig)
    await rig.pipeline.supervisor?.start()
    #expect(await rig.eventually { !rig.pipeline.stream.calls.isEmpty })
    rig.pipeline.stream.fail(.serverUnreachable)
    #expect(await rig.eventually { rig.model.connection.canReconnect })
    rig.pipeline.clock.advance(by: .seconds(90))
    #expect(rig.model.menuBarIcon == .idle)
    rig.pipeline.clock.advance(by: .seconds(31))
    #expect(await rig.eventually { rig.model.menuBarIcon == .offline })
    await rig.pipeline.supervisor?.stop()
    rig.model.stop()
  }

  @Test func presentingShowsTheSlashedBell() async {
    let rig = ModelRig()
    await started(rig)
    await rig.model.setPresenting(true)
    #expect(rig.model.menuBarIcon == .paused)
    #expect(rig.model.menuBarIcon.symbolName == "bell.slash")
    rig.model.stop()
  }
}
