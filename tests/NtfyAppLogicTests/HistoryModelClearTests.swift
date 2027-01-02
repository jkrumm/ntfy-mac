import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// "Clear" in the History window: all messages, the Open view and one topic.
@MainActor @Suite struct HistoryModelClearTests {
  private func rig() async -> HistoryModelRig {
    let rig = HistoryModelRig(pipeline: PipelineFixture(config: Config(reAlertMinPriority: 4)))
    await rig.add("calm", topic: "ci", age: 50, priority: .default)
    await rig.add("a1", topic: "alerts", age: 40, priority: .max)
    await rig.add("a2", topic: "alerts", age: 30, priority: .high)
    await rig.add("h1", topic: "home", age: 20, priority: .max)
    await rig.add("done", topic: "home", age: 10, priority: .max)
    try? await rig.pipeline.history.acknowledge(topic: "home", id: "done")
    await rig.start()
    return rig
  }

  private func waiting(_ rig: HistoryModelRig) async -> [String] {
    await rig.pipeline.history.unacknowledged(minPriority: .high).map(\.message.id)
  }

  @Test func allMessagesAcknowledgesWhatWaitsAndReadsEverything() async throws {
    let rig = await rig()
    await rig.model.clear(.all)
    #expect(await waiting(rig).isEmpty)
    #expect(rig.model.totalUnread == 0)
    #expect(!rig.model.canClear(.all))
    // A message below high priority never needed an acknowledgement.
    let calm = try await rig.pipeline.history.message(topic: "ci", id: "calm")
    #expect(calm?.isAcknowledged == false)
    #expect(calm?.isRead == true)
    rig.model.stop()
  }

  @Test func readAllReadsEverythingAndLeavesWhatIsOpen() async throws {
    let rig = await rig()
    let open = await waiting(rig)
    #expect(rig.model.canRead(.all))
    await rig.model.readAll(.all)
    #expect(rig.model.totalUnread == 0)
    #expect(!rig.model.canRead(.all))
    #expect(await waiting(rig) == open)
    rig.model.show(.open)
    await rig.model.refresh()
    #expect(!rig.model.rows.isEmpty)
    #expect(!rig.model.canRead(.open))
    rig.model.stop()
  }

  @Test func readAllOfATopicOrTheOpenViewTouchesOnlyThat() async throws {
    let rig = await rig()
    await rig.model.readAll(.topic("alerts"))
    #expect(!rig.model.canRead(.topic("alerts")))
    #expect(rig.model.canRead(.topic("ci")))
    #expect(rig.model.canRead(.open))
    rig.model.show(.open)
    await rig.model.readAll(.open)
    #expect(!rig.model.canRead(.open))
    #expect(rig.model.canRead(.topic("ci")))
    rig.model.stop()
  }

  @Test func theOpenViewClearsWhatItListsAndEmptiesIt() async {
    let rig = await rig()
    rig.model.show(.open)
    await rig.model.refresh()
    await rig.model.clear(.open)
    #expect(rig.model.rows.isEmpty)
    #expect(rig.model.resultCount == 0)
    #expect(await waiting(rig).isEmpty)
    rig.model.stop()
  }

  @Test func aTopicClearsOnlyItsOwnMessages() async {
    let rig = await rig()
    #expect(rig.model.canClear(.topic("alerts")))
    await rig.model.clear(.topic("alerts"))
    #expect(!rig.model.canClear(.topic("alerts")))
    #expect(rig.model.canClear(.topic("home")))
    #expect(await waiting(rig) == ["h1"])
    rig.model.stop()
  }

  @Test func clearLeavesAQuestionThatStillWaitsAndTakesAnExpiredOne() async throws {
    let rig = HistoryModelRig(pipeline: PipelineFixture(config: Config(reAlertMinPriority: 4)))
    let now = rig.pipeline.clock.now()
    try await rig.pipeline.history.append(
      Question("Deploy?", timeout: 600).message(id: "waiting", at: now))
    try await rig.pipeline.history.append(
      Question("Merge?", timeout: 60).message(id: "expired", at: now.addingTimeInterval(-120)))
    await rig.add("h1", topic: "home", age: 20, priority: .max)
    await rig.start()
    await rig.model.clear(.all)
    #expect(await waiting(rig) == ["waiting"])
    rig.model.stop()
  }

  @Test func aMalformedConfigAcknowledgesNothing() async {
    let rig = await rig()
    await rig.pipeline.config.breakFile()
    await rig.model.clear(.all)
    #expect(Set(await waiting(rig)) == ["a1", "a2", "h1"])
    #expect(rig.model.actionFailure != nil)
    rig.model.stop()
  }

  @Test func doneInTheOpenViewAcknowledgesNothingWhenTheConfigIsMalformed() async {
    let rig = await rig()
    rig.model.show(.open)
    await rig.model.refresh()
    await rig.pipeline.config.breakFile()
    await rig.model.done(MessageKey(topic: "alerts", id: "a1"))
    #expect(Set(await waiting(rig)) == ["a1", "a2", "h1"])
    rig.model.stop()
  }

  @Test func anOpenMessageBelowTheConfiguredMinimumIsClearedToo() async {
    let rig = HistoryModelRig(pipeline: PipelineFixture(config: Config(reAlertMinPriority: 5)))
    await rig.add("four", priority: .high)
    await rig.start()
    await rig.model.clear(.all)
    #expect(await waiting(rig).isEmpty)
    rig.model.stop()
  }
}
