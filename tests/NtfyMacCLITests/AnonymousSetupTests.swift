import Foundation
import NtfyCore
import NtfyTesting
import Synchronization
import Testing

@testable import NtfyMacCLI

/// A Keychain that cannot be read, as over SSH while it is locked.
private struct LockedSecretStore: SecretStore {
  var failure = NtfyError.permissionDenied
  func token() async throws(NtfyError) -> String? { throw failure }
  func setToken(_ token: String) async throws(NtfyError) { throw failure }
  func deleteToken() async throws(NtfyError) -> Bool { throw failure }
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

  @Test(arguments: [false, true])
  func anotherServerIsAskedForTheOldTopicsOnlyByChoice(keep: Bool) async {
    let rig = CLIRig(configured: false)
    await rig.config.save(Config(url: "https://old.test", extraTopics: ["private-a"]))
    let result = await rig.run(Self.command + (keep ? ["--keep-topics"] : []))
    #expect(result.exit == .success)
    let topics = keep ? ["private-a", "builds"] : ["builds"]
    #expect(await rig.tester.publicCalls == [.init(url: "https://new.test", topics: topics)])
    #expect(await rig.config.load().extraTopics == topics)
  }

  @Test func withNoTopicLeftTheOldOnesAreNamedAndNothingIsSent() async {
    let rig = CLIRig(configured: false)
    await rig.config.save(Config(url: "https://old.test", extraTopics: ["private-a"]))
    let result = await rig.run("setup", "--anonymous", "--url", "https://new.test")
    #expect(result.exit == .usage)
    #expect(result.stderr.contains("private-a"))
    #expect(result.stderr.contains("--keep-topics"))
    #expect(await rig.tester.publicCalls.isEmpty)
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
    #expect(await rig.secrets.token() == "tk_new\nhttps://new.test")
  }

  @Test func resettingTheTopicsSaysThatNothingIsLeft() async {
    let rig = CLIRig(configured: false)
    _ = await rig.run(Self.command)
    let result = await rig.run("subscribe", "reset")
    #expect(result.stdout.contains("Nothing is read until you add one"))
    #expect(await rig.config.load().extraTopics.isEmpty)
  }
}

/// The command line of an anonymous setup: no token, and nothing asks for one.
@Suite struct AnonymousCommandTests {
  private final class SentTokens: Sendable {
    let values = Mutex<[String?]>([])
  }

  private func rig(topics: [String] = ["builds"]) async -> CLIRig {
    let rig = CLIRig(configured: false)
    await rig.config.save(Config(url: CLIRig.serverURL, extraTopics: topics, anonymous: true))
    return rig
  }

  @Test func publishGoesOutWithoutAToken() async {
    var rig = await rig()
    let sent = SentTokens()
    let publisher = rig.publisher
    rig.adjust = {
      $0.publisher = { _, token, _ in
        sent.values.withLock { $0.append(token) }
        return publisher
      }
    }
    #expect(await rig.run("publish", "builds", "-m", "hi").exit == .success)
    #expect(await rig.run("publish", "builds", "--clear", "key").exit == .success)
    #expect(sent.values.withLock { $0 } == [nil, nil])
  }

  @Test(arguments: [["-m", "hi"], ["--clear", "key"]])
  func aRefusedPublishAsksForASignIn(flags: [String]) async {
    var rig = await rig()
    rig.publishFailure = .unauthorized
    let result = await rig.run(["publish", "builds"] + flags)
    #expect(result.exit == .auth)
    #expect(result.stderr.contains("This topic needs a sign-in. Run ntfy-mac setup."))
  }

  @Test func theListShowsTheTypedTopicsWithoutARequest() async throws {
    let rig = await rig()
    let result = await rig.run("subscribe", "--json")
    #expect(result.exit == .success)
    #expect(try result.json()["source"] as? String == "local")
    #expect(try result.json()["serverReachable"] as? Bool == false)
    #expect(result.stdout.contains("builds"))
    #expect(result.stderr.contains("cannot be asked for more"))
    #expect(await rig.topics.callCount == 0)
  }

  @Test func doctorPassesAndReadsTheTopics() async {
    let rig = await rig()
    let result = await rig.run("doctor")
    #expect(result.exit == .success, "\(result.stdout)")
    #expect(result.stdout.contains("No token, public topics only"))
    #expect(
      await rig.tester.publicCalls == [.init(url: CLIRig.serverURL, topics: ["builds"])])
    #expect(await rig.topics.callCount == 0)
  }

  @Test func doctorWithoutATopicNamesTheCommandThatAddsOne() async {
    let result = await rig(topics: []).run("doctor")
    #expect(result.exit == .runtime)
    #expect(result.stdout.contains("ntfy-mac subscribe <topic>"))
  }

  @Test(arguments: [
    (ServerTestResult.needsSignIn(topic: "builds"), ProcessExit.auth),
    (.unreachable, .serverUnreachable), (.invalid(reason: "not ntfy"), .runtime),
  ])
  func doctorFailsWhenTheTopicsCannotBeRead(answer: ServerTestResult, exit: ProcessExit) async {
    var rig = await rig()
    rig.tester = ScriptedServerTester(answer)
    #expect(await rig.run("doctor").exit == exit)
  }

  @Test func doctorFailsOnAnUnreadableKeychain() async {
    var rig = await rig()
    rig.adjust = { $0.secrets = LockedSecretStore(failure: .storage("keychain status -1")) }
    let result = await rig.run("doctor")
    #expect(result.exit == .runtime)
    #expect(result.stdout.contains("Cannot read the Keychain"))
  }

  @Test func historyCommandsUseTheServersDatabase() async throws {
    let rig = await rig()
    let server = try await rig.environment.historyServer()
    #expect(server != ServerOrigin.local)
    #expect(try await rig.environment.configuredServer() == server)
  }

  private func terminal(
    _ rig: inout CLIRig, answers: [String], secrets: [String]
  ) {
    rig.terminal = Terminal(stdinIsTTY: true, stdoutIsTTY: true)
    rig.prompter = ScriptedPrompter(answers: answers, secrets: secrets)
  }

  @Test func theWizardEndsInPublicTopics() async {
    var rig = CLIRig(configured: false)
    terminal(&rig, answers: ["new.test", "y", "builds, ops"], secrets: [""])
    let result = await rig.run("setup")
    #expect(result.exit == .success, "\(result.stderr)")
    #expect(
      await rig.config.load()
        == Config(url: "https://new.test", extraTopics: ["builds", "ops"], anonymous: true))
    #expect(await rig.secrets.token() == nil)
    #expect(await rig.topics.callCount == 0)
  }

  @Test(arguments: [["new.test", "n"], ["new.test", "y", ""], ["new.test", "y", "bad/topic"]])
  func theWizardSavesNothingWithoutAYesAndATopic(answers: [String]) async {
    var rig = CLIRig(configured: false)
    terminal(&rig, answers: answers, secrets: [""])
    #expect(await rig.run("setup").exit == .runtime)
    #expect(await rig.config.load() == Config())
    #expect(await rig.tester.publicCalls.isEmpty)
  }

  @Test func anEmptyAnswerWithAStoredTokenChangesNothing() async {
    var rig = CLIRig()
    terminal(&rig, answers: ["new.test", "y", "builds"], secrets: [""])
    let before = await rig.config.load()
    let result = await rig.run("setup")
    #expect(result.stderr.contains("Token is required."))
    #expect(!result.stderr.contains("without an account"))
    #expect(await rig.config.load() == before)
    #expect(await rig.secrets.token() == "tk_secret")
    #expect(await rig.tester.publicCalls.isEmpty)
    #expect(await rig.topics.callCount == 0)
  }
}
