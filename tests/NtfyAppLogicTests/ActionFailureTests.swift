import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyIPC
import NtfyTesting
import Testing

private let diskFull = NtfyError.storage("disk full")

private actor SwitchableConfigStore: ConfigStore {
  private var config: Config
  private var failure: NtfyError?

  init(_ config: Config = Config()) { self.config = config }

  func fail(_ error: NtfyError?) { failure = error }
  func load() -> Config { config }
  func save(_ config: Config) throws(NtfyError) {
    if let failure { throw failure }
    self.config = config
  }
  func update(_ change: @Sendable (inout Config) -> Void) throws(NtfyError) {
    if let failure { throw failure }
    change(&config)
  }
}

/// Where an acknowledge can come from.
enum AcknowledgePath: CaseIterable {
  case history, historyAll, menu, menuAll, cli, cliAll, banner
}

@MainActor @Suite struct ActionFailureTests {
  @Test(arguments: AcknowledgePath.allCases)
  func anAcknowledgementThatIsNotStoredIsReportedAndTheAlertGoesOn(
    path: AcknowledgePath
  ) async throws {
    let rig = ModelRig(pipeline: PipelineFixture(config: Config(reAlert: true)))
    let pipeline = rig.pipeline
    let history = HistoryModel(
      source: rig.source, opener: RecordingLinkOpener(), clock: pipeline.clock,
      config: pipeline.config)
    rig.model.start()
    history.start()
    #expect(await rig.eventually { history.isAvailable })

    let message = pipeline.message("m1", priority: .max)
    try await pipeline.history.append(message)
    await pipeline.delivery.deliver(message)
    #expect(await NtfyTesting.eventually { await pipeline.poster.posted.count == 1 })
    #expect(await NtfyTesting.eventually { pipeline.clock.sleeperCount >= 1 })
    #expect(await rig.eventually { rig.model.recent.count == 1 })
    await pipeline.history.setAcknowledgeFailure(diskFull)

    try await acknowledge(path, rig: rig, history: history)

    #expect(await pipeline.poster.removed.isEmpty)
    pipeline.clock.advance(by: .seconds(3600))
    #expect(await NtfyTesting.eventually { await pipeline.poster.posted.count >= 2 })
    rig.model.stop()
    history.stop()
    await pipeline.delivery.shutdown()
  }

  private func acknowledge(
    _ path: AcknowledgePath, rig: ModelRig, history: HistoryModel
  ) async throws {
    let key = MessageKey(topic: "alerts", id: "m1")
    await rig.model.loadGlance()
    let group = try #require(rig.model.glance?.open.first)
    switch path {
    case .history:
      await history.acknowledge(key)
      #expect(history.actionFailure == "Not acknowledged: disk full")
    case .historyAll:
      await history.clear(.all)
      #expect(history.actionFailure == "Not cleared: disk full")
    case .menu:
      await rig.model.done(group)
      #expect(rig.model.actionFailure == "Not done: disk full")
    case .menuAll:
      await rig.model.clear()
      #expect(rig.model.actionFailure == "Not done: disk full")
    case .cli:
      let response = await handler(rig).handle(
        Request(id: "1", command: .ack, ack: MessageTarget(topic: "alerts", id: "m1")))
      #expect(response.code == .internalError)
    case .cliAll:
      let response = await handler(rig).handle(
        Request(id: "1", command: .ackAll, ackAll: AckAllPayload(topic: nil)))
      #expect(response.code == .internalError)
    case .banner:
      let outcome = await banner(rig).handle(
        NotificationResponse(ref: MessageRef(topic: "alerts", id: "m1"), kind: .body))
      #expect(outcome == .failed(diskFull))
      rig.model.noteResponse(outcome)
      #expect(rig.model.actionFailure == "Notification not handled: disk full")
    }
  }

  private func handler(_ rig: ModelRig) -> IPCRequestHandler {
    let handles = rig.pipeline.handles
    return IPCRequestHandler(
      pipeline: { handles }, config: rig.pipeline.config, permissions: rig.permission,
      clock: rig.pipeline.clock, loginItem: InMemoryLoginItem())
  }

  private func banner(_ rig: ModelRig) -> ResponseHandler {
    ResponseHandler(
      delivery: rig.pipeline.delivery, inbox: rig.pipeline.history, config: rig.pipeline.config,
      opener: RecordingLinkOpener(), clipboard: RecordingClipboard(),
      presenter: RecordingHistoryPresenter(),
      confirmer: ScriptedActionConfirmer(answer: true), runner: RecordingHTTPActionRunner())
  }

  @Test func aBannerButtonWhoseMessageCannotBeReadIsReported() async throws {
    let rig = ModelRig()
    try await rig.pipeline.history.append(rig.pipeline.message("m1", priority: .max))
    await rig.pipeline.history.setReadFailure(diskFull)

    let outcome = await banner(rig).handle(
      NotificationResponse(
        ref: MessageRef(topic: "alerts", id: "m1"), kind: .button(id: "acknowledge")))

    #expect(outcome == .failed(diskFull))
    rig.model.noteResponse(outcome)
    #expect(rig.model.actionFailure == "Notification not handled: disk full")
    #expect(await rig.pipeline.poster.removed.isEmpty)
  }

  @Test func aFailedLinkOrSenderActionIsNotCalledUnsaved() {
    let rig = ModelRig()
    rig.model.noteResponse(.failed(.serverUnreachable))
    #expect(rig.model.actionFailure == nil)
  }

  @Test func aDeleteThatIsNotStoredKeepsTheSelectionUntilOneWorks() async {
    let rig = HistoryModelRig()
    await rig.add("m1")
    await rig.start()
    let key = MessageKey(topic: "alerts", id: "m1")
    await rig.model.select(key)
    await rig.pipeline.history.setWithdrawFailure(diskFull)

    await rig.model.delete()
    #expect(rig.model.selection == key)
    #expect(rig.model.actionFailure == "Not deleted: disk full")
    await rig.model.deleteAll(topic: "alerts")
    #expect(rig.model.selection == key)
    #expect(rig.model.actionFailure == "Not deleted: disk full")

    await rig.pipeline.history.setWithdrawFailure(nil)
    await rig.model.delete()
    #expect(rig.model.selection == nil)
    #expect(rig.model.actionFailure == nil)
    rig.model.stop()
  }

  @Test func anActionWithoutAHistoryIsReported() async {
    let pipeline = PipelineFixture()
    let model = HistoryModel(
      source: ManualPipelineSource(), opener: RecordingLinkOpener(), clock: pipeline.clock,
      config: pipeline.config)

    await model.delete(MessageKey(topic: "alerts", id: "m1"))
    #expect(model.actionFailure == "Not deleted: the history is not open")
    model.clearActionFailure()
    #expect(model.actionFailure == nil)
  }

  @Test func aPauseThatIsNotStoredLeavesTheOldStateAndSaysSo() async {
    let config = SwitchableConfigStore()
    let source = ManualPipelineSource()
    let pipeline = PipelineFixture()
    source.set(pipeline.handles)
    let model = AppModel(
      source: source, meeting: ManualMeetingState(), config: config,
      permissions: InMemoryNotificationPermission(.allowed), clock: pipeline.clock,
      configChanges: { AsyncStream { _ in } })
    await config.fail(diskFull)

    await model.pause(.indefinitely)
    #expect(model.pausedUntil == nil)
    #expect(model.actionFailure == "Not paused: disk full")

    await config.fail(nil)
    await model.pause(.indefinitely)
    #expect(model.isPausedIndefinitely)
    #expect(model.actionFailure == nil)

    await config.fail(diskFull)
    await model.resume()
    #expect(model.isPausedIndefinitely)
    #expect(model.actionFailure == "Not resumed: disk full")
  }
}
