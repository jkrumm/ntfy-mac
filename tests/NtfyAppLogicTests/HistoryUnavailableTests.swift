import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Synchronization
import Testing

private let cannotOpen = NtfyError.storage("unable to open database file")
private let reason = "The history cannot be opened (unable to open database file)"

/// Opens the history as often as the test lets it.
private final class ScriptedFactory: PipelineFactory {
  struct Pipeline: RunningPipeline {
    let handles: PipelineHandles
    func shutdown() async {}
  }

  private struct State {
    var failure: NtfyError?
    var starts: [Settings?] = []
  }

  private let handles: PipelineHandles
  private let state: Mutex<State>

  init(handles: PipelineHandles, failure: NtfyError?) {
    self.handles = handles
    state = Mutex(State(failure: failure))
  }

  var starts: [Settings?] { state.withLock { $0.starts } }
  func heal() { state.withLock { $0.failure = nil } }

  func start(settings: Settings?) async throws(NtfyError) -> any RunningPipeline {
    let failure = state.withLock { state in
      state.starts.append(settings)
      return state.failure
    }
    if let failure { throw failure }
    return Pipeline(handles: handles)
  }
}

/// A runner driven the way the app drives it: each retry reads the same configuration again.
private struct RunnerRig {
  let fixture = PipelineFixture()
  let factory: ScriptedFactory
  let runner: PipelineRunner
  let settings: Settings
  private let reloads: AsyncStream<Void>

  init(failure: NtfyError? = cannotOpen) throws {
    let (reloads, request) = AsyncStream.makeStream(of: Void.self)
    self.reloads = reloads
    factory = ScriptedFactory(handles: fixture.handles, failure: failure)
    runner = PipelineRunner(
      factory: factory, retry: ReloadRetry(clock: fixture.clock) { request.yield() })
    let resolution = try ConfigResolver.resolve(
      config: Config(url: "https://ntfy.example.com"), keychainToken: ServerToken(token: "tk_test"),
      environment: ConfigEnvironment([:]))
    guard case .configured(let settings) = resolution else { throw NtfyError.appUnavailable }
    self.settings = settings
  }

  func follow() -> Task<Void, Never> {
    Task {
      await runner.apply(.resolved(settings))
      for await _ in reloads { await runner.apply(.resolved(settings)) }
    }
  }

  /// Waits for the retry to be armed, then lets `delay` pass and the next open happen.
  /// `sleepers` is how many timers then wait: the retry and whatever else the test started.
  func passRetry(_ delay: Duration, opens: Int, sleepers: Int = 1) async -> Bool {
    guard await eventually({ fixture.clock.sleeperCount == sleepers }) else { return false }
    fixture.clock.advance(by: delay - .seconds(1))
    guard factory.starts.count == opens - 1 else { return false }
    fixture.clock.advance(by: .seconds(1))
    return await eventually { factory.starts.count == opens }
  }
}

@Suite struct HistoryUnavailableTests {
  @Test func aFailedOpenIsRetriedForGoodAndHeals() async throws {
    let rig = try RunnerRig()
    let following = rig.follow()
    #expect(await eventually { await rig.runner.historyFailure() == cannotOpen })
    var opens = 1
    for delay in ReloadRetry.defaultDelays + Array(repeating: .seconds(300), count: 3) {
      opens += 1
      #expect(await rig.passRetry(delay, opens: opens))
    }
    #expect(await rig.runner.current() == nil)

    rig.factory.heal()
    #expect(await rig.passRetry(.seconds(300), opens: opens + 1))
    #expect(await eventually { await rig.runner.current() != nil })
    #expect(await rig.runner.historyFailure() == nil)
    // Always the configured server: never the local pipeline on the same history.
    #expect(rig.factory.starts.allSatisfy { $0 == rig.settings })
    #expect(await eventually { rig.fixture.clock.sleeperCount == 0 })
    following.cancel()
    await rig.runner.stop()
  }

  @Test func stoppingEndsTheRetry() async throws {
    let rig = try RunnerRig()
    await rig.runner.apply(.resolved(rig.settings))
    #expect(await eventually { rig.fixture.clock.sleeperCount == 1 })
    await rig.runner.stop()
    #expect(await eventually { rig.fixture.clock.sleeperCount == 0 })
    await rig.runner.apply(.resolved(rig.settings))
    #expect(rig.factory.starts.count == 1)
  }

  @Test func anUnreadableConfigurationStillRunsTheLocalPipeline() async throws {
    let rig = try RunnerRig(failure: nil)
    await rig.runner.apply(.failed("keychain"))
    #expect(rig.factory.starts == [nil])
    #expect(await rig.runner.current() != nil)
    #expect(await eventually { rig.fixture.clock.sleeperCount == 1 })
    await rig.runner.stop()
  }

  @MainActor
  @Test func theMenuBarAndTheHistoryWindowShowItUntilItHeals() async throws {
    let rig = try RunnerRig()
    let clock = rig.fixture.clock
    let model = AppModel(
      source: rig.runner, meeting: ManualMeetingState(), config: rig.fixture.config,
      permissions: InMemoryNotificationPermission(.allowed), clock: clock,
      configChanges: { AsyncStream { _ in } })
    let window = HistoryModel(
      source: rig.runner, opener: RecordingLinkOpener(), clock: clock, config: rig.fixture.config)
    model.start()
    window.start()
    let following = rig.follow()
    #expect(await eventually { model.connection == .historyUnavailable(reason: reason) })
    #expect(model.menuBarIcon == .attention)
    #expect(!model.connection.needsSettings)
    #expect(await eventually { window.unavailableReason == reason })

    rig.factory.heal()
    // Beside the retry, the menu bar counts the time without a connection.
    #expect(await rig.passRetry(.seconds(2), opens: 2, sleepers: 2))
    #expect(await eventually { model.connection == .notConfigured })
    #expect(model.menuBarIcon == .idle)
    #expect(await eventually { window.isAvailable && window.unavailableReason == nil })
    following.cancel()
    model.stop()
    window.stop()
    await rig.runner.stop()
  }
}

@Suite struct ReceiveAlarmTests {
  private typealias Digest = RecordingNotificationPoster.Digest

  private let fixture = PipelineFixture(withServer: true)
  private let source = ManualPipelineSource()
  private let alarm: ReceiveAlarm

  init() {
    alarm = ReceiveAlarm(
      source: source, poster: fixture.poster, config: fixture.config,
      meeting: ManualMeetingState(), clock: fixture.clock)
  }

  private func settle() async {
    for _ in 0..<3000 { await Task.yield() }
  }

  private func advance(_ seconds: Int) async {
    await settle()
    fixture.clock.advance(by: .seconds(seconds))
    await settle()
  }

  /// Connects the fixture's stream, then has the server reject the token.
  private func halt(connection: Int) async throws {
    let supervisor = try #require(fixture.supervisor)
    #expect(await eventually { fixture.stream.calls.count == connection })
    fixture.stream.send(.open)
    #expect(await eventually { await supervisor.currentStatus == .connected })
    await settle()
    fixture.stream.fail(.unauthorized)
    #expect(await eventually { await supervisor.currentStatus == .halted(.unauthorized) })
  }

  @Test func aHaltedStreamPostsExactlyOneNotificationUntilItRecovered() async throws {
    let supervisor = try #require(fixture.supervisor)
    source.set(fixture.handles)
    await alarm.start()
    await supervisor.start()
    try await halt(connection: 1)
    await advance(119)
    #expect(await fixture.poster.digests.isEmpty)
    await advance(1)
    let expected = Digest(
      title: "ntfy-mac stopped receiving", body: "Access refused: check sign-in and topics.")
    #expect(await eventually { await fixture.poster.digests == [expected] })
    await advance(3600)
    #expect(await fixture.poster.digests.count == 1)

    await supervisor.restart()
    try await halt(connection: 2)
    await advance(120)
    #expect(await eventually { await fixture.poster.digests == [expected, expected] })
    await alarm.stop()
    await supervisor.stop()
  }

  @Test func aHaltThatIsFixedInTimePostsNothing() async throws {
    let supervisor = try #require(fixture.supervisor)
    source.set(fixture.handles)
    await alarm.start()
    await supervisor.start()
    try await halt(connection: 1)
    await advance(60)
    source.set(nil)
    await advance(3600)
    #expect(await fixture.poster.digests.isEmpty)
    await alarm.stop()
    await supervisor.stop()
  }

  @Test func aMissingHistoryIsAnnouncedOnce() async {
    source.fail(cannotOpen)
    await alarm.start()
    await advance(120)
    let expected = Digest(title: ReceiveAlarm.title, body: "\(reason).")
    #expect(await eventually { await fixture.poster.digests == [expected] })
    source.fail(cannotOpen)
    await advance(3600)
    #expect(await fixture.poster.digests.count == 1)
    await alarm.stop()
  }

  @Test func aPauseHoldsTheNotificationBackUntilItEnds() async {
    await fixture.config.update { $0.pausedUntil = PauseWindow.indefinite }
    source.fail(cannotOpen)
    await alarm.start()
    await advance(120)
    await advance(120)
    #expect(await fixture.poster.digests.isEmpty)
    await fixture.config.update { $0.pausedUntil = nil }
    await advance(120)
    #expect(await eventually { await fixture.poster.digests.count == 1 })
    await alarm.stop()
  }

  @Test func aPauseStillHoldsAfterTheConfigFileBreaks() async {
    await fixture.config.update { $0.pausedUntil = PauseWindow.indefinite }
    source.fail(cannotOpen)
    await alarm.start()
    await settle()
    await fixture.config.breakFile()
    await advance(120)
    await advance(120)
    #expect(await fixture.poster.digests.isEmpty)
    await alarm.stop()
  }

  @Test func aFailedPostIsTriedAgain() async {
    await fixture.poster.failNext(1)
    source.fail(cannotOpen)
    await alarm.start()
    await advance(120)
    #expect(await fixture.poster.digests.isEmpty)
    await advance(120)
    #expect(await eventually { await fixture.poster.digests.count == 1 })
    await alarm.stop()
  }
}
