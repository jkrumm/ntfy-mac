import Foundation
import NtfyCore
import NtfyIPC
import Testing

@testable import NtfyMacCLI

@Suite struct AskCommandTests {
  private func press(_ option: String, in rig: CLIRig) async {
    await rig.add("local", id: "answer-local-q", body: option, priority: 2)
  }

  private func errorCode(_ result: RunResult) throws -> String? {
    (try result.json()["error"] as? [String: Any])?["code"] as? String
  }

  @Test func aPressOnYesPrintsYes() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing(["ask", "Deploy v2?", "--detail", "now", "--from", "CI"]) {
      await press("Yes", in: $0)
    }
    #expect(result.exit == .success)
    #expect(result.stdout == "Yes\n")
    let calls = await rig.app.calls
    #expect(calls.map(\.request.command) == [.ask])
    #expect(calls.first?.launch == true)
    #expect(
      calls.first?.request.ask
        == AskPayload(question: "Deploy v2?", detail: "now", from: "CI", timeoutSeconds: 300))
  }

  @Test func aQuestionOnTwoLinesIsRefusedBeforeItIsAsked() async throws {
    let rig = CLIRig()
    let result = await rig.run(["ask", "Deploy?\nProd or staging?"])
    #expect(result.exit == .usage)
    #expect(await rig.app.calls.isEmpty)
  }

  @Test func jsonCarriesTheQuestionAndBothTimes() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing([
      "ask", "Which?", "--option", "main", "--option", "next", "--json",
    ]) { await press("next", in: $0) }
    let report = try result.json()
    #expect(Set(report.keys) == ["id", "answer", "askedAt", "answeredAt"])
    #expect(report["id"] as? String == "local-q")
    #expect(report["answer"] as? String == "next")
    #expect(await rig.app.calls.first?.request.ask?.options == ["main", "next"])
  }

  @Test func onlyTheAnswerToThisQuestionCounts() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing(["ask", "Go?", "--timeout", "2", "--json"]) { rig in
      await rig.add("local", id: "answer-local-other", body: "Yes")
      await rig.add("alerts", id: "answer-local-q", body: "Yes")
    }
    #expect(result.exit == .runtime)
    #expect(try errorCode(result) == "timeout")
  }

  @Test func aTimeoutClearsTheQuestion() async throws {
    let rig = CLIRig()
    let result = await rig.runAdvancing(["ask", "Go?", "--timeout", "2", "--json"])
    #expect(result.exit == .runtime)
    #expect(try errorCode(result) == "timeout")
    #expect(await rig.app.commands() == [.ask, .clear])
    #expect(
      await rig.app.calls.last?.request.clear == MessageTarget(topic: "local", id: "local-q"))
  }

  @Test func anAnswerDuringTheClearIsPrinted() async throws {
    let rig = CLIRig()
    await rig.app.whenSending {
      if await rig.app.commands().last == .clear { await press("No", in: rig) }
    }
    let result = await rig.runAdvancing(["ask", "Go?", "--timeout", "2"])
    #expect(result.exit == .success)
    #expect(result.stdout == "No\n")
  }

  @Test func ctrlCClearsTheQuestionAndIsCancelled() async throws {
    var rig = CLIRig()
    rig.adjust = { $0.runUntilInterrupted = { _ in } }
    let result = await rig.run("ask", "Go?", "--json")
    #expect(result.exit == .runtime)
    #expect(try errorCode(result) == "cancelled")
    #expect(await rig.app.commands() == [.ask, .clear])
  }

  @Test func aFailedClearIsANoteAndStillATimeout() async throws {
    let rig = CLIRig()
    await rig.app.reply(to: .clear, with: .failure(id: "1", code: .internalError, message: "disk"))
    let result = await rig.runAdvancing(["ask", "Go?", "--timeout", "2", "--json"])
    #expect(try errorCode(result) == "timeout")
    #expect(result.stderr.contains("could not be cleared"))
  }

  @Test func aHoldExitsWithHeldAndItsReason() async throws {
    let rig = CLIRig()
    await rig.app.reply(
      to: .ask, with: .failure(id: "1", code: .held, message: "You are presenting."))
    let result = await rig.run("ask", "Go?", "--json")
    #expect(result.exit == .runtime)
    #expect(try errorCode(result) == "held")
    #expect(result.stdout.contains("You are presenting."))
    #expect(await rig.app.commands() == [.ask])
  }

  @Test func anOlderAppIsOutdated() async throws {
    let rig = CLIRig()
    await rig.app.reply(
      to: .ask,
      with: .failure(id: "1", code: .badRequest, message: IPC.invalidFrameMessage))
    let result = await rig.run("ask", "Go?", "--json")
    #expect(result.exit == .runtime)
    #expect(try errorCode(result) == "app-outdated")
  }

  @Test(arguments: [
    ["ask", ""], ["ask", "Q", "--option", "A"], ["ask", "Q", "--option", "A", "--option", "A"],
    ["ask", "Q", "--option", "A", "--option", ""], ["ask", "Q", "--timeout", "0"],
    ["ask", "Q", "--option", "A", "--option", "B", "--option", "C", "--option", "D"],
  ])
  func whatCannotBeAskedIsAUsageError(_ arguments: [String]) async {
    let rig = CLIRig()
    #expect(await rig.run(arguments).exit == .usage)
    #expect(await rig.app.commands().isEmpty)
  }
}
