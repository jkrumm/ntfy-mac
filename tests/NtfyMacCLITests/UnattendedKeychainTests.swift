import NtfyCore
import Testing

@testable import NtfyMacCLI

/// `AskingSecretStore` records an issue on the read that would wait on the dialog.
@Suite struct UnattendedKeychainTests {
  private func rig(interactive: Bool) -> CLIRig {
    var rig = CLIRig()
    rig.terminal = Terminal(stdinIsTTY: interactive, stdoutIsTTY: interactive)
    rig.adjust = {
      $0.secrets = AskingSecretStore()
      $0.summaryKeys = EnvironmentSecretStore(override: nil, base: AskingSecretStore())
    }
    return rig
  }

  @Test(arguments: [false, true])
  func doctorNeverAsks(interactive: Bool) async throws {
    let result = await rig(interactive: interactive).run("doctor", "--json")
    #expect(result.exit != .success)
    #expect(result.stdout.contains("Always Allow"))
    #expect(result.stdout.contains("Skipped (token not readable)"))
  }

  @Test(arguments: [
    ["subscribe"], ["publish", "builds", "-m", "done"], ["config", "summary-key"],
  ])
  func withoutATerminalATokenCommandFailsByName(arguments: [String]) async {
    let result = await rig(interactive: false).run(arguments + ["--json"])
    #expect(result.exit == .appUnavailable)
    #expect((result.stdout + result.stderr).contains("permission-denied"))
  }

  @Test func theSummarySaysThatItsKeyWasNotRead() async {
    let rig = rig(interactive: false)
    await rig.config.update {
      $0.summary = SummarySettings(enabled: true, endpoint: "https://gw.example.com/anthropic")
    }
    for id in ["a", "b", "c"] {
      await rig.add("ci", id: id, title: "T\(id)", age: 600)
      await rig.store.markNotified(topic: "ci", id: id, at: rig.clock.now())
    }
    let result = await rig.run("summary", "--since", "1h")
    #expect(result.exit == .success)
    #expect(result.stderr.contains("No summary key used"))
  }

  @Test func atATerminalTheReadMayAsk() async {
    var rig = CLIRig()
    rig.terminal = Terminal(stdinIsTTY: true, stdoutIsTTY: true)
    rig.adjust = { $0.secrets = ApprovedOnlyWhenAsked() }
    let result = await rig.run("subscribe")
    #expect(result.exit == .success)
  }
}

/// A person at the terminal allows the read; without the dialog it is refused.
private struct ApprovedOnlyWhenAsked: SecretStore {
  func token() async throws(NtfyError) -> String? { "tk_secret\nhttps://ntfy.test" }
  func tokenWithoutAsking() async throws(NtfyError) -> String? { throw .permissionDenied }
  func setToken(_ token: String) async throws(NtfyError) {}
  func deleteToken() async throws(NtfyError) -> Bool { false }
}
