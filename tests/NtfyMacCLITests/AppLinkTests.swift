import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyIPC
import NtfyTesting
import Testing

@testable import NtfyMacCLI

private actor Launches {
  private(set) var count = 0
  func record() { count += 1 }
}

private actor Answers {
  private(set) var calls = 0
  private let notReadyFor: Int
  private let permanent: Bool
  init(notReadyFor: Int, permanent: Bool = false) {
    self.notReadyFor = notReadyFor
    self.permanent = permanent
  }

  func next(_ request: Request) -> Response {
    calls += 1
    return calls <= notReadyFor
      ? .failure(
        id: request.id, code: .appUnavailable, message: "starting", permanent: permanent)
      : .success(id: request.id)
  }
}

/// The app's own request handler over fakes, with no server, whose pipeline is missing for the
/// first `restartingFor` requests, as during a rebuild.
private actor RestartingPipeline {
  nonisolated let poster = RecordingNotificationPoster()
  nonisolated let history = InMemoryHistoryStore(clock: FakeClock())
  private(set) var asked = 0
  private let restartingFor: Int

  init(restartingFor: Int) { self.restartingFor = restartingFor }

  private func next(_ handles: PipelineHandles) -> PipelineHandles? {
    asked += 1
    return asked <= restartingFor ? nil : handles
  }

  nonisolated func server(_ socket: URL) -> IPCServer {
    let clock = FakeClock()
    let config = InMemoryConfigStore(Config())
    let handles = PipelineHandles(
      store: history,
      delivery: DeliveryService(
        poster: poster, history: history, inbox: history, config: config, clock: clock),
      supervisor: nil, attachments: StubAttachmentFetcher())
    let handler = IPCRequestHandler(
      pipeline: { await self.next(handles) }, config: config,
      permissions: InMemoryNotificationPermission(.allowed), clock: clock,
      loginItem: InMemoryLoginItem())
    return IPCServer(path: socket) { await handler.handle($0) }
  }
}

extension FakeClock {
  /// Returns once a task is parked in `sleep`. The wall-clock bound only catches a test that never parks;
  /// it is generous because a loaded runner can take tens of seconds to schedule the parked task.
  fileprivate func untilSleeping() async throws {
    try #require(await eventually(timeout: .seconds(120)) { sleeperCount > 0 })
  }
}

/// One at a time: each socket server keeps a dispatch thread polling, and too many of them at once
/// stall the whole test process on a three-core runner.
@Suite(.serialized) struct AppLinkTests {
  private let socket = URL(
    fileURLWithPath: "/tmp/ntfylink-\(UUID().uuidString.prefix(8))/app.sock")
  private let app = URL(fileURLWithPath: "/tmp/NtfyMac.app")
  private let ping = Request(id: "1", command: .ping)

  private func serve() -> IPCServer {
    IPCServer(path: socket) { .success(id: $0.id) }
  }

  private func cleanup() {
    try? FileManager.default.removeItem(at: socket.deletingLastPathComponent())
  }

  @Test func aRunningAppAnswersWithoutALaunch() async throws {
    defer { cleanup() }
    let server = serve()
    try server.start()
    let launches = Launches()
    let link = AppLink(socket: socket, app: app) { _ in
      await launches.record()
      return true
    }
    let response = try await link.send(ping)
    #expect(response.status == .success)
    #expect(await launches.count == 0)
    await server.stop()
  }

  @Test func aDownAppIsLaunchedAndRetried() async throws {
    defer { cleanup() }
    let server = serve()
    let launches = Launches()
    let link = AppLink(
      socket: socket, app: app,
      launch: { _ in
        await launches.record()
        try? await Task.sleep(for: .milliseconds(100))
        return (try? server.start()) != nil
      }, launchTimeout: .seconds(60))
    let response = try await link.send(ping)
    #expect(response.status == .success)
    #expect(await launches.count == 1)
    await server.stop()
  }

  @Test func aSocketThatAnswersNotReadyAfterAColdLaunchIsRetried() async throws {
    defer { cleanup() }
    let answers = Answers(notReadyFor: 3)
    let server = IPCServer(path: socket) { await answers.next($0) }
    // Real-time deadline: generous, so a starved runner cannot end the retries early.
    let link = AppLink(
      socket: socket, app: app, launch: { _ in (try? server.start()) != nil },
      launchTimeout: .seconds(60))
    let response = try await link.send(ping)
    #expect(response.status == .success)
    #expect(await answers.calls == 4)
    await server.stop()
  }

  @Test func notReadyForeverReturnsTheAppsAnswerAtTheDeadline() async throws {
    defer { cleanup() }
    let answers = Answers(notReadyFor: .max)
    let server = IPCServer(path: socket) { await answers.next($0) }
    let clock = FakeClock()
    let link = AppLink(
      socket: socket, app: app, launch: { _ in (try? server.start()) != nil },
      launchTimeout: .milliseconds(1500), clock: clock)
    let pending = Task { try await link.send(ping) }
    // The retry loop parks on the fake clock after every attempt; nothing moves until we say so.
    try await clock.untilSleeping()
    clock.advance(by: .milliseconds(20))
    try await clock.untilSleeping()
    clock.advance(by: .seconds(2))
    let response = try await pending.value
    #expect(response.code == .appUnavailable)
    #expect(await answers.calls == 2)
    await server.stop()
  }

  @Test func aPermanentAnswerFromARunningAppIsNotRetried() async throws {
    defer { cleanup() }
    let answers = Answers(notReadyFor: .max, permanent: true)
    let server = IPCServer(path: socket) { await answers.next($0) }
    try server.start()
    let launches = Launches()
    let link = AppLink(socket: socket, app: app) { _ in
      await launches.record()
      return true
    }
    let response = try await link.send(ping)
    #expect(response.code == .appUnavailable)
    #expect(await answers.calls == 1)
    #expect(await launches.count == 0)
    await server.stop()
  }

  @Test func aRestartingAppIsAskedAgainAndPostsOnce() async throws {
    defer { cleanup() }
    let pipeline = RestartingPipeline(restartingFor: 2)
    let server = pipeline.server(socket)
    try server.start()
    let launches = Launches()
    let link = AppLink(
      socket: socket, app: app,
      launch: { _ in
        await launches.record()
        return true
      }, launchTimeout: .seconds(60))
    var rig = CLIRig()
    rig.adjust = { $0.app = link }
    let result = await rig.run("notify", "-m", "x")
    #expect(result.exit == .success)
    #expect(await pipeline.asked == 3)
    #expect(await eventually { await pipeline.poster.posted.count == 1 })
    #expect(await pipeline.history.recent(limit: 5).count == 1)
    #expect(await launches.count == 0)
    await server.stop()
  }

  @Test func aRestartThatNeverEndsExitsFourAfterTheLimit() async throws {
    defer { cleanup() }
    let pipeline = RestartingPipeline(restartingFor: .max)
    let server = pipeline.server(socket)
    try server.start()
    let clock = FakeClock()
    let link = AppLink(
      socket: socket, app: app, launch: { _ in true }, launchTimeout: .milliseconds(1500),
      clock: clock)
    var rig = CLIRig()
    rig.adjust = { $0.app = link }
    let pending = Task { [rig] in await rig.run("notify", "-m", "x") }
    try await clock.untilSleeping()
    clock.advance(by: .seconds(2))
    let result = await pending.value
    #expect(result.exit == .appUnavailable)
    #expect(result.stderr.contains("restarting"))
    #expect(await pipeline.history.recent(limit: 5).isEmpty)
    await server.stop()
  }

  @Test func reconnectWithoutAServerIsAskedOnce() async throws {
    defer { cleanup() }
    let pipeline = RestartingPipeline(restartingFor: 0)
    let server = pipeline.server(socket)
    try server.start()
    let link = AppLink(socket: socket, app: app, launch: { _ in true })
    let response = try await link.send(Request(id: "1", command: .reconnect))
    #expect(response.code == .appUnavailable)
    #expect(await pipeline.asked == 1)
    await server.stop()
  }

  @Test func anAppThatNeverComesUpIsUnavailable() async {
    defer { cleanup() }
    let link = AppLink(
      socket: socket, app: app, launch: { _ in true }, launchTimeout: .milliseconds(200))
    await #expect(throws: NtfyError.appUnavailable) { try await link.send(ping) }
  }

  @Test func aLaunchThatFailsIsUnavailable() async {
    let link = AppLink(socket: socket, app: app, launch: { _ in false })
    await #expect(throws: NtfyError.appUnavailable) { try await link.send(ping) }
  }

  @Test func aDownAppIsNotLaunchedWhenLaunchingIsOff() async {
    defer { cleanup() }
    let launches = Launches()
    let link = AppLink(socket: socket, app: app) { _ in
      await launches.record()
      return true
    }
    await #expect(throws: NtfyError.appUnavailable) { try await link.send(ping, launch: false) }
    #expect(await launches.count == 0)
  }

  @Test func onlyAnUpdateCheckWaitsLongerAndAHungAppIsNamed() async throws {
    defer { cleanup() }
    let server = IPCServer(path: socket) { request in
      try? await Task.sleep(for: .milliseconds(600))
      return .success(id: request.id)
    }
    try server.start()
    let link = AppLink(
      socket: socket, app: app, launch: { _ in true }, responseTimeout: .milliseconds(100),
      updateCheckTimeout: .seconds(60))
    let check = Request(id: "2", command: .update, update: UpdatePayload(check: true))
    #expect(try await link.send(check).status == .success)
    await #expect(throws: NtfyError.appTimedOut) { try await link.send(ping) }
    #expect(NtfyError.appTimedOut.cliMessage.contains("did not answer in time"))
    #expect(NtfyError.appTimedOut.code == NtfyError.appUnavailable.code)
    #expect(ProcessExit(error: NtfyError.appTimedOut) == .appUnavailable)
    await server.stop()
  }

  @Test func noEnclosingAppMeansUnavailable() async {
    let link = AppLink(socket: socket, app: nil, launch: { _ in true })
    await #expect(throws: NtfyError.appUnavailable) { try await link.send(ping) }
  }
}
