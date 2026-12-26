import Foundation
import NtfyCore
import NtfyIPC
import Testing

@testable import NtfyMacCLI

@Suite struct UpdateCommandTests {
  private func reply(
    _ status: UpdateStatusPayload, to app: FakeApp, as command: Command = .update
  ) async {
    await app.reply(to: command, with: .success(id: "x", result: ResultPayload(update: status)))
  }

  @Test func checkAsksTheAppToProbeAndReportsWhatItFound() async throws {
    let app = FakeApp()
    await reply(
      UpdateStatusPayload(
        channel: "direct", currentVersion: "2.0.0", latestVersion: "2.1.0", updateAvailable: true),
      to: app)
    let result = await CLIRig(app: app).run("update", "--check", "--json")
    #expect(result.exit == .success)
    let json = try result.json()
    #expect(json["updateAvailable"] as? Bool == true && json["latest"] as? String == "2.1.0")
    #expect(json["started"] as? Bool == false)
    let call = try #require(await app.calls.first)
    #expect(call.request.update == UpdatePayload(check: true) && call.launch)
  }

  @Test func withoutCheckItStartsTheAppsFlowAndReturnsAtOnce() async throws {
    let app = FakeApp()
    await reply(UpdateStatusPayload(channel: "direct", currentVersion: "2.0.0"), to: app)
    let result = await CLIRig(app: app).run("update")
    #expect(result.exit == .success)
    #expect(result.stdout.contains("follow the prompt"))
    #expect(try #require(await app.calls.first).request.update == UpdatePayload(check: false))
  }

  @Test func upToDateIsSaidPlainly() async {
    let result = await CLIRig().run("update", "--check")
    #expect(result.stdout.contains("Up to date"))
  }

  @Test(arguments: [
    ("unsigned", "Developer ID"),
    ("disabled", "NTFY_MAC_NO_SELF_UPDATE"), ("disabled", "could not be read or saved"),
    ("team-mismatch", "different team"),
  ])
  func aReasonIsExplainedWithExitZero(reason: String, words: String) async throws {
    let app = FakeApp()
    await reply(
      UpdateStatusPayload(channel: "direct", currentVersion: "2.0.0", reason: reason), to: app)
    let text = await CLIRig(app: app).run("update")
    #expect(text.exit == .success && text.stdout.contains(words))
    let json = try await CLIRig(app: app).run("update", "--json").json()
    #expect(json["reason"] as? String == reason && json["started"] as? Bool == false)
  }

  @Test func theEnvironmentSwitchAnswersWithoutTheApp() async throws {
    let app = FakeApp()
    var rig = CLIRig(app: app)
    rig.variables = ["NTFY_MAC_NO_SELF_UPDATE": "1"]
    let result = await rig.run("update", "--json")
    #expect(result.exit == .success)
    #expect(try result.json()["reason"] as? String == "disabled")
    let text = await rig.run("update").stdout
    #expect(text.contains("Unset it") && !text.contains("recorded team"))
    #expect(await app.calls.isEmpty)
  }

  @Test func anOlderAppIsRecognisedByItsInvalidFrameAnswer() async throws {
    let app = FakeApp()
    await app.reply(
      to: .update, with: .failure(id: "", code: .badRequest, message: IPC.invalidFrameMessage))
    let result = await CLIRig(app: app).run("update", "--json")
    #expect(result.exit == .runtime)
    let error = try #require(try result.json()["error"] as? [String: Any])
    #expect(error["code"] as? String == "app-outdated")
  }

  @Test func aDownAppIsExitFour() async {
    let result = await CLIRig(app: FakeApp(failure: .appUnavailable)).run("update")
    #expect(result.exit == .appUnavailable)
  }

  @Test(arguments: [["update"], ["update", "--check"]])
  func aReasonOnlyAnOlderAppSendsIsNamedAndNeverReadsAsUpToDate(arguments: [String]) async throws {
    let app = FakeApp()
    await reply(
      UpdateStatusPayload(channel: "homebrew", currentVersion: "2.0.0", reason: "homebrew"),
      to: app)
    let text = await CLIRig(app: app).run(arguments)
    #expect(text.exit == .success && text.stdout.contains("(homebrew)"))
    #expect(!text.stdout.contains("Up to date") && !text.stdout.contains("follow the prompt"))
    let json = try await CLIRig(app: app).run(arguments + ["--json"]).json()
    #expect(json["reason"] as? String == "homebrew" && json["channel"] as? String == "direct")
    #expect(json["started"] as? Bool == false)
  }
}
