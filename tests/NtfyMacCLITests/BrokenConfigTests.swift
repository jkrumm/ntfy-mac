import Foundation
import NtfyCore
import NtfyPlatform
import Testing

@testable import NtfyMacCLI

/// A `config.json` that cannot be read or written, against the real file store.
@Suite struct BrokenConfigTests {
  static let broken = "{ not json"

  private func rig(content: String = broken) throws -> CLIRig {
    var rig = CLIRig()
    try rig.scratch.write(content, to: "config/config.json")
    let file = rig.paths.configFile
    rig.adjust = { $0.config = FileConfigStore(url: file) }
    return rig
  }

  private func content(_ rig: CLIRig) throws -> String {
    try String(contentsOf: rig.paths.configFile, encoding: .utf8)
  }

  @Test(arguments: [
    ["config"], ["config", "show"], ["config", "get", "reAlert"], ["config", "sounds"],
    ["config", "dismiss"], ["config", "topic"], ["config", "topic", "show", "alerts"],
    ["config", "quiet-hours"], ["config", "meeting"], ["ls"], ["search", "disk"], ["tail"],
    ["glance"],
    ["read", "alerts", "m1"], ["summary"], ["subscribe", "builds"], ["unsubscribe", "builds"],
    ["config", "set", "summary.endpoint", "http://llm.test"],
  ])
  func readingCommandsFailWithTheStorageCode(arguments: [String]) async throws {
    let result = try await rig().run(arguments + ["--json"])
    #expect(result.exit == .runtime)
    #expect(result.stdout.contains("\"code\":\"storage\""))
  }

  @Test func historyCommandsStillWorkWithTheServerVariable() async throws {
    var rig = try rig()
    rig.variables["NTFY_URL"] = CLIRig.serverURL
    await rig.add(id: "m1")
    #expect(await rig.run("ls", "--json").stdout.contains("m1"))
    #expect(await rig.run("read", "alerts", "m1").exit == .success)
  }

  @Test func whatIsOpenStaysUnknownWithTheServerVariable() async throws {
    var rig = try rig()
    rig.variables["NTFY_URL"] = CLIRig.serverURL
    await rig.add(id: "m1", priority: 5)
    #expect(await rig.run("glance").exit == .runtime)
    let report = try await rig.run("status", "--json").json()
    let history = try #require(report["history"] as? [String: Any])
    #expect(history["total"] as? Int == 1)
    #expect(history["open"] is NSNull)
    #expect(history["older"] is NSNull)
  }

  @Test func statusExitsZeroKeepsItsKeysAndNamesTheFile() async throws {
    let rig = try rig()
    let result = await rig.run("status", "--json")
    #expect(result.exit == .success)
    let report = try result.json()
    #expect(report["configured"] as? Bool == false)
    #expect(report.keys.contains("server"))
    #expect(report.keys.contains("history"))
    #expect(result.stderr.contains(rig.paths.configFile.path))
    #expect(result.stderr.contains("ntfy-mac doctor"))
    #expect(await rig.run("status").stdout.contains("config unreadable"))
  }

  @Test func doctorBlamesTheConfigForTheHistory() async throws {
    let rig = try rig()
    try FileManager.default.createDirectory(
      at: rig.paths.dataDirectory, withIntermediateDirectories: true)
    try Data().write(to: rig.paths.databaseURL)
    let result = await rig.run("doctor", "--json")
    #expect(result.stdout.contains("Config file unreadable, history not checked"))
    #expect(!result.stdout.contains("History database unreadable"))
  }

  @Test func setupChangesNeitherTheFileNorTheKeychain() async throws {
    let rig = try rig()
    let result = await rig.run("setup", "--url", "https://new.test", "--token", "tk_new")
    #expect(result.exit == .runtime)
    #expect(await rig.secrets.token() == "tk_secret")
    #expect(try content(rig) == Self.broken)
  }

  @Test func theWizardEndsOnAStorageErrorWithoutARetry() async throws {
    var rig = try rig()
    rig.terminal = Terminal(stdinIsTTY: true, stdoutIsTTY: true)
    rig.prompter = ScriptedPrompter(answers: ["new.test"], secrets: ["tk_new"])
    let result = await rig.run("setup")
    #expect(result.exit == .runtime)
    #expect(!result.stderr.contains("Connection failed"))
  }

  @Test(arguments: ["tk_old", nil] as [String?])
  func aFailedWriteLeavesTheOldTokenAndComesAfterTheNewOne(old: String?) async {
    var rig = CLIRig(configured: false)
    if let old { await rig.secrets.setToken(old) }
    let store = UnwritableConfigStore(secrets: rig.secrets)
    rig.adjust = { $0.config = store }
    let result = await rig.run("setup", "--url", "https://new.test", "--token", "tk_new")
    #expect(result.exit == .runtime)
    #expect(await store.tokenAtWrite == "tk_new\nhttps://new.test")
    #expect(await rig.secrets.token() == old)
  }

  @Test(arguments: [true, false])
  func setupAgainstPlainHTTPFollowsAllowInsecure(allowed: Bool) async throws {
    var rig = CLIRig(configured: false)
    await rig.config.save(Config(allowInsecure: allowed))
    let source = rig.topics
    rig.adjust = {
      $0.topicSource = { url, _, allowInsecure in
        if url.scheme == "http" && !allowInsecure { return RefusingTopicSource() }
        return source
      }
    }
    let result = await rig.run("setup", "--url", "http://ntfy.test", "--token", "tk_x", "--json")
    #expect(result.exit == (allowed ? .success : .runtime))
    #expect(result.stdout.contains("insecure-server") == !allowed)
    #expect(await rig.secrets.token() == (allowed ? "tk_x\nhttp://ntfy.test" : nil))
  }
}

private struct RefusingTopicSource: TopicSource {
  func subscribedTopics() async throws(NtfyError) -> [String] { throw .insecureServer }
}

private actor UnwritableConfigStore: ConfigStore {
  private let secrets: any SecretStore
  private(set) var tokenAtWrite: String?

  init(secrets: any SecretStore) { self.secrets = secrets }

  func load() -> Config { Config() }
  func save(_ config: Config) throws(NtfyError) { throw .storage("read-only") }
  func update(_ change: @Sendable (inout Config) -> Void) async throws(NtfyError) {
    tokenAtWrite = try await secrets.token()
    throw .storage("read-only")
  }
}
