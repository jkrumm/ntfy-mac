import Foundation
import NtfyCore
import NtfyTesting
import Testing

@testable import NtfyAppLogic

/// A config store whose `update` fails on demand.
private actor FlakyConfigStore: ConfigStore {
  private let base: InMemoryConfigStore
  private var updatesBeforeFailure: Int?

  init(_ config: Config, updatesBeforeFailure: Int?) {
    base = InMemoryConfigStore(config)
    self.updatesBeforeFailure = updatesBeforeFailure
  }

  func load() async -> Config { await base.load() }
  func save(_ config: Config) async { await base.save(config) }
  func update(_ change: @Sendable (inout Config) -> Void) async throws(NtfyError) {
    if let left = updatesBeforeFailure {
      if left == 0 { throw .storage("disk full") }
      updatesBeforeFailure = left - 1
    }
    await base.update(change)
  }
}

/// A config store that cannot be read, and counts the writes it accepts.
private actor UnreadableConfigStore: ConfigStore {
  private(set) var updates = 0

  func load() async throws(NtfyError) -> Config { throw .storage("unreadable") }
  func save(_ config: Config) async {}
  func update(_ change: @Sendable (inout Config) -> Void) async throws(NtfyError) { updates += 1 }
}

private struct FailingSecretStore: SecretStore {
  func token() async -> String? { "tk_old" }
  func setToken(_ token: String) async throws(NtfyError) { throw .permissionDenied }
  func deleteToken() async -> Bool { false }
}

/// Takes one token and then no other.
private actor OnceSecretStore: SecretStore {
  private var stored = "tk_old"
  private var writes = 0
  func token() async -> String? { stored }
  func setToken(_ token: String) async throws(NtfyError) {
    guard writes == 0 else { throw .permissionDenied }
    writes += 1
    stored = token
  }
  func deleteToken() async -> Bool { false }
}

/// Gives the token up and takes none back.
private actor OneWaySecretStore: SecretStore {
  private var stored: String? = "tk_old"
  func token() async -> String? { stored }
  func setToken(_ token: String) async throws(NtfyError) { throw .permissionDenied }
  func deleteToken() async -> Bool {
    stored = nil
    return true
  }
}

@Suite struct ServerConnectionTests {
  private let old = Config(url: "https://old.example.com")

  private func connection(
    config: any ConfigStore, secrets: any SecretStore = InMemorySecretStore(token: "tk_old")
  ) -> ServerConnection {
    ServerConnection(
      config: config, secrets: secrets, tester: ScriptedServerTester(.ok(topics: [])))
  }

  @Test func aFailingConfigWriteLeavesTheOldTokenAndURL() async {
    let config = FlakyConfigStore(old, updatesBeforeFailure: 0)
    let secrets = InMemorySecretStore(token: "tk_old")
    let result = await connection(config: config, secrets: secrets)
      .testAndSave(urlText: "https://new.example.com", tokenText: "tk_new")
    guard case .finished(.invalid(let reason)) = result else {
      Issue.record("expected invalid, got \(result)")
      return
    }
    #expect(reason.contains("saving failed"))
    #expect(await config.load().url == "https://old.example.com")
    #expect(await secrets.token() == "tk_old")
  }

  @Test func savingATokenTurnsAnonymousOff() async {
    let config = InMemoryConfigStore(Config(url: "https://old.example.com", anonymous: true))
    _ = await connection(config: config, secrets: InMemorySecretStore())
      .testAndSave(urlText: "https://old.example.com", tokenText: "tk_new")
    #expect(await config.load().anonymous == false)
  }

  @Test func aFailingKeychainWriteRestoresTheOldURL() async {
    let anonymous = Config(url: "https://old.example.com", anonymous: true)
    let config = FlakyConfigStore(anonymous, updatesBeforeFailure: nil)
    let result = await connection(config: config, secrets: FailingSecretStore())
      .testAndSave(urlText: "https://new.example.com", tokenText: "tk_new")
    guard case .finished(.invalid) = result else {
      Issue.record("expected invalid, got \(result)")
      return
    }
    #expect(await config.load() == anonymous)
  }

  @Test func aFailingKeychainWriteWritesNoConfig() async {
    let config = UnreadableConfigStore()
    let result = await connection(config: config, secrets: FailingSecretStore())
      .testAndSave(urlText: "https://new.example.com", tokenText: "tk_new")
    guard case .finished(.invalid) = result else {
      Issue.record("expected invalid, got \(result)")
      return
    }
    #expect(await config.updates == 0)
  }

  @Test func aFailingTokenRestoreIsReported() async {
    let config = FlakyConfigStore(old, updatesBeforeFailure: 0)
    let result = await connection(config: config, secrets: OnceSecretStore())
      .testAndSave(urlText: "https://new.example.com", tokenText: "tk_new")
    guard case .finished(.invalid(let reason)) = result else {
      Issue.record("expected invalid, got \(result)")
      return
    }
    #expect(reason.contains("previous token could not be restored"))
  }

  @Test(arguments: [
    ("https://old.example.com", ["private-a"], []),
    ("https://new.example.com", [], ["private-a"]),
  ])
  func aTokenSaveTakesTopicsOnlyToTheirOwnServer(
    typed: String, kept: [String], dropped: [String]
  ) async {
    let config = InMemoryConfigStore(
      Config(url: "https://old.example.com", extraTopics: ["private-a"]))
    let state = await connection(config: config, secrets: InMemorySecretStore(token: "tk_old"))
      .testAndSave(urlText: typed, tokenText: "tk_new")
    #expect(state.isSaved)
    #expect((state.droppedTopicsNote != nil) == !dropped.isEmpty)
    #expect(await config.load().extraTopics == kept)
  }

  @Test func aPublicSaveNeverAsksAnotherServerForTheOldTopics() async {
    let config = InMemoryConfigStore(
      Config(url: "https://old.example.com", extraTopics: ["private-a"]))
    let tester = ScriptedServerTester(.ok(topics: ["builds"]))
    let connection = ServerConnection(
      config: config, secrets: InMemorySecretStore(), tester: tester)

    let none = await connection.testAndSavePublic(
      urlText: "ntfy.sh", topicText: "", removeToken: false)
    guard case .finished(.invalid(let reason)) = none else {
      Issue.record("expected invalid, got \(none)")
      return
    }
    #expect(reason.contains("private-a"))
    #expect(await tester.publicCalls.isEmpty)

    let outcome = await connection.testAndSavePublic(
      urlText: "ntfy.sh", topicText: "builds", removeToken: false)
    #expect(outcome == .saved(topics: ["builds"], dropped: ["private-a"]))
    #expect(await tester.publicCalls == [.init(url: "https://ntfy.sh", topics: ["builds"])])
    #expect(await config.load().extraTopics == ["builds"])
  }

  @Test func aPublicTopicNeedsNoToken() async {
    let config = InMemoryConfigStore(Config())
    let tester = ScriptedServerTester(.ok(topics: ["builds"]))
    let outcome = await ServerConnection(
      config: config, secrets: InMemorySecretStore(), tester: tester
    ).testAndSavePublic(urlText: "ntfy.sh", topicText: " builds ", removeToken: false)
    #expect(outcome == .saved(topics: ["builds"], dropped: []))
    #expect(
      await config.load()
        == Config(url: "https://ntfy.sh", extraTopics: ["builds"], anonymous: true))
    #expect(await tester.publicCalls == [.init(url: "https://ntfy.sh", topics: ["builds"])])
    #expect(await tester.calls.isEmpty)
  }

  @Test(arguments: [("tk_old", nil), (nil, "tk_file")] as [(String?, String?)])
  func aStoredTokenStaysWithoutTheYes(keychain: String?, file: String?) async {
    let before = Config(url: "https://old.example.com", token: file)
    let config = InMemoryConfigStore(before)
    let secrets = InMemorySecretStore(token: keychain)
    let tester = ScriptedServerTester(.ok(topics: ["builds"]))
    let outcome = await ServerConnection(config: config, secrets: secrets, tester: tester)
      .testAndSavePublic(urlText: "ntfy.sh", topicText: "builds", removeToken: false)
    #expect(outcome == .needsTokenRemoval)
    #expect(await secrets.token() == keychain)
    #expect(await config.load() == before)
    #expect(await tester.publicCalls.isEmpty)
    #expect(await tester.calls.isEmpty)
  }

  @Test func theYesRemovesTheTokenOnceThePublicTestPassed() async {
    let config = InMemoryConfigStore(old)
    let secrets = InMemorySecretStore(token: "tk_old")
    let outcome = await connection(config: config, secrets: secrets)
      .testAndSavePublic(urlText: "ntfy.sh", topicText: "builds", removeToken: true)
    #expect(outcome == .saved(topics: [], dropped: []))
    #expect(await secrets.token() == nil)
    #expect(await config.load().anonymous)
  }

  @Test func aFailingPublicTestKeepsTheToken() async {
    let config = InMemoryConfigStore(old)
    let secrets = InMemorySecretStore(token: "tk_old")
    let tester = ScriptedServerTester(.needsSignIn(topic: "builds"))
    let outcome = await ServerConnection(config: config, secrets: secrets, tester: tester)
      .testAndSavePublic(urlText: "ntfy.sh", topicText: "builds", removeToken: true)
    #expect(outcome == .finished(.needsSignIn(topic: "builds")))
    #expect(await secrets.token() == "tk_old")
    #expect(await config.load() == old)
  }

  @Test func aFailingPublicWritePutsTheTokenBack() async {
    let config = FlakyConfigStore(old, updatesBeforeFailure: 0)
    let secrets = InMemorySecretStore(token: "tk_old")
    let outcome = await connection(config: config, secrets: secrets)
      .testAndSavePublic(urlText: "ntfy.sh", topicText: "builds", removeToken: true)
    guard case .finished(.invalid(let reason)) = outcome else {
      Issue.record("expected invalid, got \(outcome)")
      return
    }
    #expect(reason.contains("saving failed"))
    #expect(!reason.contains("could not be put back"))
    #expect(await secrets.token() == "tk_old")
    #expect(await config.load() == old)
  }

  @Test func aTokenThatCannotBePutBackIsReported() async {
    let config = FlakyConfigStore(old, updatesBeforeFailure: 0)
    let outcome = await connection(config: config, secrets: OneWaySecretStore())
      .testAndSavePublic(urlText: "ntfy.sh", topicText: "builds", removeToken: true)
    guard case .finished(.invalid(let reason)) = outcome else {
      Issue.record("expected invalid, got \(outcome)")
      return
    }
    #expect(reason.contains("could not be put back"))
  }

  @Test func theEnvironmentTokenRulesPublicTopicsOut() async {
    let config = InMemoryConfigStore(old)
    let tester = ScriptedServerTester(.ok(topics: []))
    var connection = ServerConnection(
      config: config, secrets: InMemorySecretStore(), tester: tester)
    connection.environment = ConfigEnvironment(token: "tk_env")
    let outcome = await connection.testAndSavePublic(
      urlText: "ntfy.sh", topicText: "builds", removeToken: true)
    guard case .finished(.invalid(let reason)) = outcome else {
      Issue.record("expected invalid, got \(outcome)")
      return
    }
    #expect(reason.contains("NTFY_TOKEN"))
    #expect(await tester.publicCalls.isEmpty)
    #expect(await config.load() == old)
  }

  @Test func anEmptyTokenFieldReusesTheStoredToken() async {
    let config = InMemoryConfigStore(old)
    let secrets = InMemorySecretStore(token: "tk_old")
    let tester = ScriptedServerTester(.ok(topics: []))
    let result = await ServerConnection(config: config, secrets: secrets, tester: tester)
      .testAndSave(urlText: "https://old.example.com", tokenText: "  ")
    #expect(result == .finished(.ok(topics: [])))
    #expect(await tester.calls.map(\.token) == ["tk_old"])
    #expect(await secrets.token() == "tk_old\nhttps://old.example.com")
    #expect(await config.load().url == "https://old.example.com")
  }

  @Test(arguments: [
    ("https://old.example.com", "https://new.example.com"),
    ("https://old.example.com", "https://old.example.com:8443"),
    ("https://old.example.com", "http://old.example.com"),
    ("https://old.example.com", "https://old.example.com@new.example.com"),
    ("http://old.example.com:8080", "https://old.example.com:8080"),
    (nil, "https://old.example.com"),
  ])
  func theSavedTokenIsNotSentToAnotherServer(saved: String?, typed: String) async {
    let config = InMemoryConfigStore(Config(url: saved))
    let tester = ScriptedServerTester(.ok(topics: []))
    let result = await ServerConnection(
      config: config, secrets: InMemorySecretStore(token: "tk_old"), tester: tester
    ).testAndSave(urlText: typed, tokenText: "")
    #expect(
      result == .finished(.invalid(reason: "This is another server. Enter its access token.")))
    #expect(await tester.calls.isEmpty)
    #expect(await config.load().url == saved)
  }

  @Test(arguments: [
    ("https://old.example.com", "https://old.example.com/ntfy"),
    ("https://old.example.com", "HTTPS://Old.Example.COM"),
    ("https://old.example.com", "old.example.com:443"),
    ("http://old.example.com:80", "http://old.example.com"),
    ("http://old.example.com", "https://old.example.com"),
  ])
  func theSavedTokenStaysWithItsServer(saved: String, typed: String) async {
    let tester = ScriptedServerTester(.ok(topics: []))
    let result = await connectionResult(saved: saved, typed: typed, tester: tester)
    #expect(result == .finished(.ok(topics: [])))
    #expect(await tester.calls.map(\.token) == ["tk_old"])
  }

  @Test func aTypedTokenGoesToTheNewServer() async {
    let tester = ScriptedServerTester(.ok(topics: []))
    let result = await connectionResult(
      saved: "https://old.example.com", typed: "https://new.example.com", token: "tk_new",
      tester: tester)
    #expect(result == .finished(.ok(topics: [])))
    #expect(await tester.calls.map(\.token) == ["tk_new"])
  }

  private func connectionResult(
    saved: String, typed: String, token: String = "", tester: ScriptedServerTester
  ) async -> ServerTestState {
    await ServerConnection(
      config: InMemoryConfigStore(Config(url: saved)),
      secrets: InMemorySecretStore(token: "tk_old"), tester: tester
    ).testAndSave(urlText: typed, tokenText: token)
  }
}
