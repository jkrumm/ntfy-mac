import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Synchronization
import Testing

private final class RecordingFactory: PipelineFactory {
  struct Pipeline: RunningPipeline {
    let handles: PipelineHandles
    func shutdown() async {}
  }

  private let handles: PipelineHandles
  private let state = Mutex<[Settings?]>([])

  init(handles: PipelineHandles) { self.handles = handles }

  var starts: [Settings?] { state.withLock { $0 } }

  func start(settings: Settings?) async throws(NtfyError) -> any RunningPipeline {
    state.withLock { $0.append(settings) }
    return Pipeline(handles: handles)
  }
}

@MainActor
@Suite struct TokenBindingTests {
  @Test func aChangedAddressGetsNoTokenAndTheAppAsksForOne() async {
    // An install from before: the Keychain token names no server yet.
    let config = InMemoryConfigStore(Config(url: "https://old.example.com"))
    let secrets = InMemorySecretStore(token: "tk_saved")
    let fixture = PipelineFixture()
    let factory = RecordingFactory(handles: fixture.handles)
    let runner = PipelineRunner(factory: factory, retry: ReloadRetry(clock: fixture.clock) {})
    let model = AppModel(
      source: runner, meeting: ManualMeetingState(), config: config,
      permissions: InMemoryNotificationPermission(.allowed), clock: fixture.clock,
      configChanges: { AsyncStream { _ in } })
    model.start()
    func reload() async {
      await runner.apply(
        await SettingsOutcome.read(config: config, secrets: secrets, environment: .init()))
    }

    await reload()
    #expect(factory.starts.map { $0?.token } == ["tk_saved"])
    #expect(await secrets.token() == "tk_saved\nhttps://old.example.com")

    await config.update { $0.url = "https://new.example.com" }
    await reload()
    // The old pipeline is gone and what replaced it has no server, so no request can be made.
    #expect(factory.starts.count == 2)
    #expect(factory.starts.last == .some(nil))
    #expect(await runner.tokenNeeded() == "https://new.example.com")
    let asks = ConnectionSummary.needsAttention(
      reason: "Enter the access token for https://new.example.com")
    #expect(await eventually { model.connection == asks })

    await config.update { $0.url = "https://old.example.com" }
    await reload()
    #expect(factory.starts.last??.token == "tk_saved")
    #expect(await runner.tokenNeeded() == nil)
    model.stop()
    await runner.stop()
  }
}
