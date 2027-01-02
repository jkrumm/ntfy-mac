import Foundation
import NtfyCore
import Testing

@testable import NtfyMacCLI

@Suite struct SetupStandardInputTests {
  private static let flags = ["setup", "--url", "https://x.example.com", "--token", "-"]

  private func rig(_ input: String) -> CLIRig {
    var rig = CLIRig(configured: false, topics: ["ops"])
    rig.stdin = Data(input.utf8)
    return rig
  }

  @Test(arguments: [[], ["--json"]])
  func theTokenIsStoredFromStdinAndPrintedNowhere(extra: [String]) async {
    let rig = rig("tk_x\n")
    let result = await rig.run(Self.flags + extra)
    #expect(result.exit == .success)
    #expect(await rig.secrets.token() == "tk_x\nhttps://x.example.com")
    #expect(!(result.stdout + result.stderr).contains("tk_x"))
  }

  @Test(arguments: ["", " \n", "tk_x\nsecond line\n"])
  func unusableStdinIsAUsageErrorThatStoresNothing(input: String) async {
    let rig = rig(input)
    let result = await rig.run(Self.flags)
    #expect(result.exit == .usage)
    #expect(result.stderr.contains("| ntfy-mac setup"))
    #expect(!result.stderr.contains("tk_x"))
    #expect(await rig.secrets.token() == nil)
    #expect(await rig.config.load().url == nil)
  }

  @Test func aTerminalIsAUsageErrorThatShowsThePipe() async {
    var rig = rig("tk_x")
    rig.terminal = Terminal(stdinIsTTY: true, stdoutIsTTY: true)
    let result = await rig.run(Self.flags)
    #expect(result.exit == .usage)
    #expect(result.stderr.contains("| ntfy-mac setup"))
    #expect(await rig.secrets.token() == nil)
  }

  @Test func theNamedTopicsAreSubscribed() async throws {
    let rig = rig("tk_x")
    let result = await rig.run(
      Self.flags + ["--topic", "alerts", "--topic", "builds", "--topic", "ops", "--json"])
    #expect(result.exit == .success)
    #expect(await rig.config.load().extraTopics == ["alerts", "builds", "ops"])
    #expect(try result.json()["topics"] as? [String] == ["ops", "alerts", "builds"])
  }

  @Test func anonymousRefusesATokenFromStdin() async {
    let rig = rig("tk_x")
    let result = await rig.run(Self.flags + ["--anonymous"])
    #expect(result.exit == .usage)
    #expect(await rig.secrets.token() == nil)
  }

  @Test func aStoredTokenThatNeedsADialogDoesNotStopIt() async {
    var rig = rig("tk_x")
    let store = WriteOnlySecretStore()
    rig.adjust = { $0.secrets = store }
    let result = await rig.run(Self.flags)
    #expect(result.exit == .success)
    #expect(await store.written == ["tk_x\nhttps://x.example.com"])
  }
}

/// A stored item that only a dialog would let the CLI read; writing it works.
private actor WriteOnlySecretStore: SecretStore {
  private(set) var written: [String] = []

  func token() async throws(NtfyError) -> String? {
    Issue.record("read that would wait on the Keychain dialog")
    throw .permissionDenied
  }

  func tokenWithoutAsking() async throws(NtfyError) -> String? { throw .permissionDenied }
  func setToken(_ token: String) async throws(NtfyError) { written.append(token) }
  func deleteToken() async throws(NtfyError) -> Bool {
    Issue.record("an unreadable token must not be deleted")
    return false
  }
}
