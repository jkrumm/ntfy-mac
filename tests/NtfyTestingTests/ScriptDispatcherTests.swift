import Foundation
import NtfyCore
import NtfyTesting
import Synchronization
import Testing

// A literal address that always parses.
// swift-format-ignore: NeverForceUnwrap
private let server = URL(string: "https://ntfy.test")!
private let script = "/usr/local/bin/on-build"

private final class FakeRunner: ScriptRunning, Sendable {
  struct Run: Sendable {
    let path: String
    let input: Data
    let variables: [String: String]
  }

  private struct State {
    var runs: [Run] = []
    var ended = 0
  }

  private let state = Mutex(State())
  let mode: UInt16
  /// Runs of these messages last until they are cancelled.
  let hanging: Set<String>
  let userID: UInt32 = 501

  init(mode: UInt16 = 0o755, hanging: Set<String> = []) {
    self.mode = mode
    self.hanging = hanging
  }

  var runs: [Run] { state.withLock { $0.runs } }
  var ids: [String] { runs.compactMap { $0.variables["NTFY_ID"] } }
  var ended: Int { state.withLock { $0.ended } }

  func facts(of path: String) throws(NtfyError) -> ScriptFileFacts {
    ScriptFileFacts(isRegularFile: true, owner: 501, mode: mode)
  }

  func run(
    path: String, input: Data, variables: [String: String]
  ) async throws(NtfyError) -> Int32 {
    state.withLock { $0.runs.append(Run(path: path, input: input, variables: variables)) }
    guard hanging.contains(variables["NTFY_ID"] ?? "") else { return 0 }
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    for await _ in stream {}
    continuation.finish()
    state.withLock { $0.ended += 1 }
    return 143
  }
}

private final class Failures: ScriptFailureRecording, Sendable {
  private let state = Mutex<[ScriptFailure]>([])
  var reasons: [String] { state.withLock { $0.map(\.reason) } }
  func record(_ failure: ScriptFailure) { state.withLock { $0.append(failure) } }
}

private struct Rig {
  let clock = FakeClock()
  let runner: FakeRunner
  let failures = Failures()
  let dispatcher: ScriptDispatcher

  init(
    runner: FakeRunner = FakeRunner(), path: String = script,
    chosenOn: String = "https://ntfy.test",
    hasToken: Bool = true, mute: Bool = false
  ) {
    self.runner = runner
    let settings = TopicSettings(mute: mute, run: path, runOrigin: chosenOn)
    dispatcher = ScriptDispatcher(
      server: server, hasToken: hasToken,
      config: InMemoryConfigStore(Config(topicSettings: ["builds": settings])), runner: runner,
      failures: failures, clock: clock)
  }

  func message(_ id: String, title: String? = nil, age: TimeInterval = 0) -> NtfyMessage {
    NtfyMessage(
      id: id, topic: "builds", time: clock.now().addingTimeInterval(-age), title: title,
      body: "done", tags: ["a", "b"])
  }

  func deliver(_ messages: NtfyMessage...) async {
    await dispatcher.enqueue(messages)
    await dispatcher.idle()
  }
}

@Suite struct ScriptDispatcherTests {
  @Test func runsOncePerStoredMessageAndNotForItsReplay() async throws {
    let rig = Rig(mute: true)
    let dispatcher = rig.dispatcher
    let ingest = MessageIngest(
      history: InMemoryHistoryStore(), delivery: RecordingDelivery(),
      cursor: InMemoryCursorStore(nil), onStored: { await dispatcher.enqueue($0) })
    try await ingest.ingest(rig.message("1"))
    try await ingest.ingest(rig.message("1"))
    await dispatcher.idle()
    #expect(rig.runner.ids == ["1"])
    #expect(rig.runner.runs.first?.path == script)
  }

  @Test func aMessageOfSixMinutesAgoStartsNothing() async {
    let rig = Rig()
    await rig.deliver(rig.message("old", age: 6 * 60), rig.message("new", age: 4 * 60))
    #expect(rig.runner.ids == ["new"])
  }

  @Test func theMessageReachesTheScriptAsText() async throws {
    let rig = Rig()
    await rig.deliver(rig.message("1", title: "$(touch /tmp/x)\0;"))
    let run = try #require(rig.runner.runs.first)
    #expect(run.path == script)
    #expect(run.variables["NTFY_TITLE"] == "$(touch /tmp/x);")
    #expect(run.variables["NTFY_TAGS"] == "a,b")
    #expect(run.variables["NTFY_TOKEN"] == nil)
    let json = try #require(JSONSerialization.jsonObject(with: run.input) as? [String: Any])
    #expect(json["title"] as? String == "$(touch /tmp/x)\0;")
    #expect(json["message"] as? String == "done")
  }

  @Test(arguments: [
    (UInt16(0o757), script, "writable by group or others"),
    (UInt16(0o775), script, "writable by group or others"),
    (UInt16(0o644), script, "not executable"),
    (UInt16(0o755), "bin/on-build", "not absolute"),
  ])
  func anUnsafeFileIsRefused(mode: UInt16, path: String, reason: String) async {
    let rig = Rig(runner: FakeRunner(mode: mode), path: path)
    await rig.deliver(rig.message("1"))
    #expect(rig.runner.runs.isEmpty)
    #expect(rig.failures.reasons.first?.contains(reason) == true)
  }

  @Test(arguments: [
    (false, "https://ntfy.test", "without a token"),
    (true, "https://other.test", "another server"),
  ])
  func anUnsafeConnectionIsRefused(hasToken: Bool, chosenOn: String, reason: String) async {
    let rig = Rig(chosenOn: chosenOn, hasToken: hasToken)
    await rig.deliver(rig.message("1"))
    #expect(rig.runner.runs.isEmpty)
    #expect(rig.failures.reasons.first?.contains(reason) == true)
  }

  @Test func aRunOverTheLimitIsEndedAndTheNextOneStarts() async {
    let rig = Rig(runner: FakeRunner(hanging: ["1"]))
    await rig.dispatcher.enqueue([rig.message("1"), rig.message("2")])
    await rig.clock.waitForSleepers(atLeast: 1)
    rig.clock.advance(by: ScriptDispatcher.timeLimit)
    await rig.dispatcher.idle()
    #expect(rig.runner.ids == ["1", "2"])
    #expect(rig.runner.ended == 1)
    #expect(rig.failures.reasons == ["the script was ended after 60 seconds"])
  }

  @Test func startsAreLimitedPerMinute() async {
    let rig = Rig()
    for number in 1...12 { await rig.deliver(rig.message("\(number)")) }
    #expect(rig.runner.runs.count == ScriptDispatcher.startsPerMinute)
    rig.clock.advance(by: .seconds(61))
    await rig.deliver(rig.message("13"))
    #expect(rig.runner.ids.last == "13")
  }

  @Test func atMostTwentyMessagesWait() async {
    let rig = Rig(runner: FakeRunner(hanging: ["0"]))
    await rig.dispatcher.enqueue([rig.message("0")])
    await rig.clock.waitForSleepers(atLeast: 1)
    await rig.dispatcher.enqueue((1...25).map { rig.message("\($0)") })
    #expect(rig.failures.reasons.count == 5)
    await rig.dispatcher.stop()
    #expect(rig.runner.ids == ["0"])
    #expect(rig.runner.ended == 1)
  }
}
