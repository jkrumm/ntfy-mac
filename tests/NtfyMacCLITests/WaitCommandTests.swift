import Foundation
import NtfyCore
import NtfyIPC
import Testing

@testable import NtfyMacCLI

@Suite struct WaitCommandTests {
  private func message(_ result: RunResult) throws -> [String: Any] { try result.json() }

  @Test func aMessageThatArrivesAfterTheStartMatches() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing(
      ["wait", "--topic", "alerts", "--match", "approved", "--json"]
    ) { rig in
      await rig.add("alerts", id: "other", body: "something else")
      await rig.add("alerts", id: "yes", body: "Deploy APPROVED by Johannes")
    }
    #expect(result.exit == .success)
    let found = try message(result)
    #expect(found["id"] as? String == "yes")
    let call = try #require(await rig.app.calls.first)
    #expect(call.request.command == .status)
    #expect(call.launch)
  }

  private func errorCode(_ result: RunResult) throws -> String? {
    (try result.json()["error"] as? [String: Any])?["code"] as? String
  }

  private func status(topics: [String]?, connection: String = "connected") -> Response {
    .success(
      id: "1",
      result: ResultPayload(
        status: StatusResult(connection: connection, appVersion: "t", topics: topics)))
  }

  private func waitAfterQ(_ rig: CLIRig) async -> RunResult {
    await rig.runAdvancing([
      "wait", "--topic", "alerts", "--match", "approved", "--after", "q", "--min-priority", "3",
      "--timeout", "3", "--json",
    ])
  }

  @Test func afterMatchesAReplyStoredBeforeWaitStarted() async throws {
    let rig = CLIRig()
    await rig.add("alerts", id: "q", body: "approved?", priority: 1, age: 90)
    await rig.add("alerts", id: "yes", body: "approved", age: 90)
    let result = await waitAfterQ(rig)
    #expect(try message(result)["id"] as? String == "yes")
  }

  @Test func afterIgnoresOlderRowsAndTheMessageItself() async throws {
    let rig = CLIRig()
    await rig.add("alerts", id: "old", body: "approved", age: 40)
    await rig.add("alerts", id: "q", body: "approved?", age: 30)
    let result = await waitAfterQ(rig)
    #expect(try errorCode(result) == "timeout")
  }

  @Test func afterAnUnknownIdIsNotFound() async throws {
    let result = await waitAfterQ(CLIRig())
    #expect(result.exit == .runtime)
    #expect(try errorCode(result) == "not-found")
  }

  @Test func aReplyStoredWhileTheAppIsAskedMatches() async throws {
    let rig = CLIRig()
    await rig.app.whenSending { await rig.add("alerts", id: "yes", body: "approved") }
    let result = await rig.runAdvancing([
      "wait", "--topic", "alerts", "--match", "approved", "--timeout", "3", "--json",
    ])
    #expect(try message(result)["id"] as? String == "yes")
  }

  @Test func aCatchUpOfOlderMessagesDoesNotMatch() async throws {
    let rig = CLIRig()
    await rig.app.whenSending {
      await rig.add("alerts", id: "earlier", body: "approved", age: 5)
    }
    let result = await rig.runAdvancing([
      "wait", "--topic", "alerts", "--match", "approved", "--timeout", "3", "--json",
    ])
    #expect(try errorCode(result) == "timeout")
  }

  @Test func anUnfollowedTopicFailsAtOnce() async throws {
    let rig = CLIRig()
    await rig.app.reply(to: .status, with: status(topics: ["builds", "local"]))
    let result = await rig.run("wait", "--topic", "alerts", "--match", "x", "--json")
    #expect(result.exit == .runtime)
    #expect(try errorCode(result) == "not-subscribed")
    #expect(result.stderr.contains("ntfy-mac subscribe alerts"))
  }

  @Test func aJustSubscribedTopicIsAskedForAgain() async throws {
    let rig = CLIRig()
    await rig.config.update { $0.extraTopics = ["alerts"] }
    await rig.app.reply(to: .status, with: status(topics: ["local"]))
    let result = await rig.runAdvancing([
      "wait", "--topic", "alerts", "--match", "go", "--timeout", "3", "--json",
    ]) { rig in
      await rig.app.reply(
        to: .status,
        with: .success(
          id: "1",
          result: ResultPayload(
            status: StatusResult(
              connection: "connected", appVersion: "t", topics: ["alerts", "local"]))))
      await rig.add("alerts", id: "yes", body: "go")
    }
    #expect(try message(result)["id"] as? String == "yes")
  }

  @Test func aConnectingAppIsAskedForTenSecondsThenWaitedOn() async throws {
    let rig = CLIRig()
    await rig.app.reply(to: .status, with: status(topics: nil, connection: "connecting"))
    let result = await rig.runAdvancing([
      "wait", "--topic", "alerts", "--match", "x", "--timeout", "12", "--json",
    ])
    #expect(try errorCode(result) == "timeout")
    #expect(result.stderr.contains("cannot check that the app follows alerts"))
    #expect(await rig.app.calls.count == 21)
  }

  @Test func aDownAppExitsFour() async throws {
    let rig = CLIRig(app: FakeApp(failure: .appUnavailable))
    let result = await rig.run("wait", "--topic", "alerts", "--match", "x", "--json")
    #expect(result.exit == .appUnavailable)
    #expect(try errorCode(result) == "app-unavailable")
  }

  @Test func messagesAlreadyInTheHistoryNeverMatch() async throws {
    let rig = CLIRig()
    await rig.add("alerts", id: "early", body: "approved", age: 5)
    let result = await rig.runAdvancing([
      "wait", "--topic", "alerts", "--match", "approved", "--timeout", "3", "--json",
    ])
    #expect(result.exit == .runtime)
    let error = try #require(try result.json()["error"] as? [String: Any])
    #expect(error["code"] as? String == "timeout")
  }

  @Test func titleAndRegexAreSearched() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing(
      ["wait", "--topic", "alerts", "--match", "/^release v\\d+$/", "--json"]
    ) { rig in
      await rig.add("alerts", id: "no", body: "release v1 done")
      await rig.add("alerts", id: "yes", body: "details", title: "release v42")
    }
    #expect(try message(result)["id"] as? String == "yes")
  }

  @Test func otherTopicsAndLowPrioritiesAreIgnored() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing(
      ["wait", "--topic", "alerts", "--match", "go", "--min-priority", "4", "--json"]
    ) { rig in
      await rig.add("builds", id: "wrong-topic", body: "go", priority: 5)
      await rig.add("alerts", id: "too-low", body: "go", priority: 3)
      await rig.add("alerts", id: "right", body: "go", priority: 4)
    }
    #expect(try message(result)["id"] as? String == "right")
  }

  @Test func timeoutExitsOneWithTheTimeoutCode() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing([
      "wait", "--topic", "alerts", "--match", "never", "--timeout", "2", "--json",
    ])
    #expect(result.exit == .runtime)
    let error = try #require(try result.json()["error"] as? [String: Any])
    #expect(error["code"] as? String == "timeout")
    #expect(error["exitCode"] as? Int == 1)
    #expect(rig.clock.now().timeIntervalSince(Date(timeIntervalSince1970: 1_700_000_000)) >= 2)
  }

  @Test func ackAcknowledgesTheMatchThroughTheApp() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing(
      ["wait", "--topic", "alerts", "--match", "ok", "--ack"]
    ) { rig in
      await rig.add("alerts", id: "m9", body: "ok")
    }
    #expect(result.exit == .success)
    #expect(result.stdout.contains("alerts/m9"))
    let call = try #require(await rig.app.calls.last)
    #expect(call.request.command == .ack)
    #expect(call.request.ack == MessageTarget(topic: "alerts", id: "m9"))
  }

  @Test func ackWithTheAppDownFailsBeforeAnyMessage() async throws {
    let rig = CLIRig(app: FakeApp(failure: .appUnavailable))
    let result = await rig.run("wait", "--topic", "alerts", "--match", "ok", "--ack", "--json")
    #expect(result.exit == .appUnavailable)
    #expect(!result.stdout.contains("\"id\""))
  }

  @Test(arguments: [
    ["wait", "--match", "x"], ["wait", "--topic", "alerts"],
    ["wait", "--topic", "alerts", "--match", "/(/"],
    ["wait", "--topic", "alerts", "--match", ""],
    ["wait", "--topic", "alerts", "--match", "x", "--timeout", "0"],
    ["wait", "--topic", "alerts", "--match", "x", "--timeout", "soon"],
    ["wait", "--topic", "alerts", "--match", "x", "--min-priority", "9"],
    ["wait", "--topic", "bad topic", "--match", "x"],
  ])
  func invalidInvocationsAreUsageErrors(arguments: [String]) async {
    #expect(await CLIRig().run(arguments).exit == .usage, "\(arguments)")
  }

  @Test func pathLikeTextIsASubstringNotARegex() throws {
    let matcher = try MessageMatcher("/usr/bin")
    let hit = NtfyMessage(id: "1", topic: "t", time: Date(), body: "see /usr/bin/env")
    #expect(matcher.matches(hit))
    let ignoreCase = try MessageMatcher("/WARN/i")
    #expect(ignoreCase.matches(NtfyMessage(id: "2", topic: "t", time: Date(), body: "a warning")))
  }
}
