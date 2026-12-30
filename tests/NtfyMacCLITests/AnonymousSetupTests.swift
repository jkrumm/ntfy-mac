import Foundation
import NtfyCore
import NtfyTesting
import Testing

@testable import NtfyMacCLI

/// A Keychain that cannot be read, as over SSH while it is locked.
private struct LockedSecretStore: SecretStore {
  func token() async throws(NtfyError) -> String? { throw .permissionDenied }
  func setToken(_ token: String) async throws(NtfyError) { throw .permissionDenied }
  func deleteToken() async throws(NtfyError) -> Bool { throw .permissionDenied }
}

/// Holds a config but refuses every write; remembers the Keychain token at that moment.
private actor ReadOnlyConfigStore: ConfigStore {
  private let config: Config
  private let secrets: any SecretStore
  private(set) var tokensAtWrite: [String?] = []

  init(_ config: Config, secrets: any SecretStore) {
    self.config = config
    self.secrets = secrets
  }

  func load() -> Config { config }
  func save(_ config: Config) throws(NtfyError) { throw .storage("read-only") }
  func update(_ change: @Sendable (inout Config) -> Void) async throws(NtfyError) {
    tokensAtWrite.append(try await secrets.token())
    throw .storage("read-only")
  }
}

/// `setup --anonymous`: a stored token would win and go to the new server, so it is never sent,
/// never dropped by itself and never lost to a failed write.
@Suite struct AnonymousSetupTests {
  private static let command = [
    "setup", "--anonymous", "--url", "https://new.test", "--topic", "builds",
  ]

  @Test func savesTheChoiceAndTheTopicsWithoutAskingTheAccount() async throws {
    let rig = CLIRig(configured: false)
    await rig.config.save(Config(extraTopics: ["alerts"]))
    let result = await rig.run(Self.command + ["--topic", "ops", "--topic", "alerts", "--json"])
    #expect(result.exit == .success)
    #expect(try result.json()["url"] as? String == "https://new.test")
    let expected = Config(
      url: "https://new.test", extraTopics: ["alerts", "builds", "ops"], anonymous: true)
    #expect(await rig.config.load() == expected)
    #expect(
      await rig.tester.publicCalls
        == [.init(url: "https://new.test", topics: ["alerts", "builds", "ops"])])
    #expect(await rig.topics.callCount == 0)
  }

  @Test(arguments: [true, false])
  func aStoredTokenEndsItBeforeAnyRequestOrWrite(inKeychain: Bool) async {
    let rig = CLIRig(configured: inKeychain)
    if !inKeychain { await rig.config.save(Config(url: CLIRig.serverURL, token: "tk_file")) }
    let before = await rig.config.load()
    let result = await rig.run(Self.command)
    #expect(result.exit == .runtime)
    #expect(result.stderr.contains("--forget-token"))
    #expect(await rig.tester.publicCalls.isEmpty)
    #expect(await rig.topics.callCount == 0)
    #expect(await rig.config.load() == before)
    #expect(await rig.secrets.token() == (inKeychain ? "tk_secret" : nil))
    #expect(await rig.app.commands().isEmpty)
  }

  @Test func forgetTokenNeverSendsTheOldTokenAndDeletesItEverywhere() async {
    let rig = CLIRig()
    await rig.config.save(Config(url: CLIRig.serverURL, token: "tk_file"))
    let result = await rig.run(Self.command + ["--forget-token"])
    #expect(result.exit == .success)
    // The test that ran takes no token; the one that sends a token did not run.
    #expect(await rig.tester.publicCalls.count == 1)
    #expect(await rig.tester.calls.isEmpty)
    #expect(await rig.topics.callCount == 0)
    #expect(await rig.secrets.token() == nil)
    let config = await rig.config.load()
    #expect(config.token == nil)
    #expect(config.anonymous)
  }

  @Test func aFailedTestKeepsTheTokenAndTheConfig() async {
    var rig = CLIRig()
    rig.tester = ScriptedServerTester(.needsSignIn(topic: "builds"))
    let before = await rig.config.load()
    let result = await rig.run(Self.command + ["--forget-token"])
    #expect(result.exit == .auth)
    #expect(result.stderr.contains("This topic needs a sign-in."))
    #expect(await rig.secrets.token() == "tk_secret")
    #expect(await rig.config.load() == before)
  }

  @Test func aFailedWriteKeepsTheToken() async {
    var rig = CLIRig()
    let store = ReadOnlyConfigStore(Config(url: CLIRig.serverURL), secrets: rig.secrets)
    rig.adjust = { $0.config = store }
    let result = await rig.run(Self.command + ["--forget-token"])
    #expect(result.exit == .runtime)
    #expect(await store.tokensAtWrite == [nil], "deleted before the write")
    #expect(await rig.secrets.token() == "tk_secret")
  }

  @Test func theTokenVariableAlwaysRefuses() async {
    var rig = CLIRig(configured: false)
    rig.variables["NTFY_TOKEN"] = "tk_env"
    let result = await rig.run(Self.command + ["--forget-token"])
    #expect(result.exit == .runtime)
    #expect(result.stderr.contains("NTFY_TOKEN"))
    #expect(await rig.tester.publicCalls.isEmpty)
    #expect(await rig.config.load() == Config())
  }

  @Test func aLockedKeychainIsAFailureNotAMissingToken() async {
    var rig = CLIRig(configured: false)
    rig.adjust = { $0.secrets = LockedSecretStore() }
    let result = await rig.run(Self.command + ["--forget-token"])
    #expect(result.exit == .appUnavailable)
    #expect(await rig.tester.publicCalls.isEmpty)
    #expect(await rig.config.load() == Config())
  }

  @Test(arguments: [
    ["--anonymous", "--url", "https://new.test", "--token", "tk_x"],
    ["--anonymous", "--topic", "builds"],
    ["--anonymous", "--url", "https://new.test"],
    ["--anonymous", "--url", "https://new.test", "--topic", "bad topic"],
    ["--url", "https://new.test", "--token", "tk_x", "--topic", "builds"],
    ["--url", "https://new.test", "--token", "tk_x", "--forget-token"],
  ])
  func wrongCombinationsAreUsageErrors(flags: [String]) async {
    let rig = CLIRig(configured: false)
    #expect(await rig.run(["setup"] + flags).exit == .usage)
    #expect(await rig.config.load() == Config())
  }

  @Test func savingATokenLaterRemovesTheKey() async {
    let rig = CLIRig(configured: false)
    _ = await rig.run(Self.command)
    _ = await rig.run("setup", "--url", "https://new.test", "--token", "tk_new")
    let config = await rig.config.load()
    #expect(!config.anonymous)
    #expect(config.extraTopics == ["builds"])
    #expect(await rig.secrets.token() == "tk_new")
  }

  @Test func resettingTheTopicsSaysThatNothingIsLeft() async {
    let rig = CLIRig(configured: false)
    _ = await rig.run(Self.command)
    let result = await rig.run("subscribe", "reset")
    #expect(result.stdout.contains("Nothing is read until you add one"))
    #expect(await rig.config.load().extraTopics.isEmpty)
  }

  @Test func publishAndTopicListingSayNotConfiguredWithoutAToken() async {
    let rig = CLIRig(configured: false)
    await rig.config.save(Config(url: CLIRig.serverURL, anonymous: true))
    for arguments in [["publish", "builds", "-m", "hi"], ["subscribe"]] {
      let result = await rig.run(arguments + ["--json"])
      #expect(result.exit == .runtime)
      #expect(result.stdout.contains("not-configured"), "\(arguments): \(result.stdout)")
    }
    #expect(await rig.publisher.requests.isEmpty)
    #expect(await rig.run("doctor").stdout.contains("not configured"))
    #expect(await rig.topics.callCount == 0)
  }
}
