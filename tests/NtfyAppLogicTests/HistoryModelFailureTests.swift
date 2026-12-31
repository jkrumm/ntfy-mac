import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// Holds whoever arrives until the test opens it.
actor ReadGate {
  private(set) var held = false
  private var waiter: CheckedContinuation<Void, Never>?

  func wait() async {
    held = true
    await withCheckedContinuation { waiter = $0 }
  }

  func open() {
    waiter?.resume()
    waiter = nil
  }
}

private actor UnwritableConfigStore: ConfigStore {
  func load() -> Config { Config() }
  func save(_ config: Config) throws(NtfyError) { throw .storage("disk full") }
  func update(_ change: @Sendable (inout Config) -> Void) throws(NtfyError) {
    throw .storage("disk full")
  }
}

@MainActor @Suite struct HistoryModelFailureTests {
  @Test func aStaleReadOfTheSelectionLeavesANewerSelectionAlone() async {
    let rig = HistoryModelRig()
    await rig.add("first", age: 10, sequenceID: "one")
    await rig.add("second", age: 5)
    await rig.start()
    let first = MessageKey(topic: "alerts", id: "first")
    let second = MessageKey(topic: "alerts", id: "second")
    await rig.model.select(first)
    // Hidden from the list, the selection is read on its own.
    rig.model.minPriority = .max
    await rig.model.refresh()

    let gate = ReadGate()
    await rig.pipeline.history.setBeforeMessage { id in
      if id == "first" { await gate.wait() }
    }
    let reload = Task { await rig.model.refresh() }
    #expect(await NtfyTesting.eventually { await gate.held })
    await rig.pipeline.history.setBeforeMessage(nil)
    try? await rig.pipeline.history.withdraw(topic: "alerts", sequenceID: "one")
    let selecting = Task { await rig.model.select(second) }
    #expect(await rig.eventually { rig.model.selection == second })
    await gate.open()
    await reload.value
    await selecting.value

    #expect(rig.model.selection == second)
    #expect(rig.model.detail?.key == second)
    rig.model.stop()
  }

  @Test func aTopicSettingThatIsNotStoredIsReported() async {
    let source = ManualPipelineSource()
    let pipeline = PipelineFixture()
    source.set(pipeline.handles)
    let model = HistoryModel(
      source: source, opener: RecordingLinkOpener(), clock: pipeline.clock,
      config: UnwritableConfigStore())

    await model.setMute(true, topic: "alerts")

    #expect(model.topicFailure == "The setting for alerts was not saved: disk full")
    model.clearTopicFailure()
    #expect(model.topicFailure == nil)
  }
}
