import Foundation
import NtfyCore
import NtfyTesting
import Testing

@testable import NtfyMacCLI

@Suite struct SummaryCommandTests {
  private func configured(_ rig: CLIRig, key: String? = "door") async {
    await rig.config.update {
      $0.summary = SummarySettings(enabled: true, endpoint: "https://gw.example.com/anthropic")
    }
    if let key { await rig.summaryKeys.setToken(key) }
  }

  private func shown(_ rig: CLIRig, id: String, age: TimeInterval = 600, priority: Int = 3) async {
    await rig.add("ci", id: id, body: "body", title: "T\(id)", priority: priority, age: age)
    await rig.store.markNotified(topic: "ci", id: id, at: rig.clock.now())
  }

  @Test(arguments: ["openai", "gemini", "ollama", "custom"])
  func switchingTheProviderSendsTheOldKeyNowhere(provider: String) async {
    let rig = CLIRig()
    await configured(rig)
    let set = await rig.run("config", "set", "summary.provider", provider)
    #expect(set.exit == .success, "\(set.stderr)")
    let config = await rig.config.load()
    // The endpoint alone: `auto` would fall back to this Mac's model.
    let asked = await rig.environment.summarizers.summarizer(
      for: config.summary, allowInsecure: false)
    // `custom` keeps the endpoint, so the key stays where it was saved for.
    if provider == "openai" || provider == "gemini" { #expect(asked == nil) }
    let saved = await rig.summaryKeys.token()
    #expect(saved == "door\nhttps://gw.example.com/anthropic")
  }

  @Test func aKeyStoredForAnOwnServerWithoutAnAddressReachesNoPreset() async {
    let rig = CLIRig()
    _ = await rig.run("config", "set", "summary.provider", "custom")
    await rig.summaryKeys.setToken("door")
    _ = await rig.run("config", "set", "summary.provider", "openai")
    let summary = await rig.config.load().summary
    let asked = await rig.environment.summarizers.summarizer(for: summary, allowInsecure: false)
    #expect(asked == nil)
  }

  @Test func pickingAProviderWritesEndpointAndModelAndResetClearsThem() async {
    let rig = CLIRig()
    _ = await rig.run("config", "set", "summary.provider", "openai")
    #expect(
      await rig.config.load().summary
        == SummarySettings(provider: .openai, endpoint: "https://api.openai.com/v1"))
    _ = await rig.run("config", "set", "summary.model", "other")
    let reset = await rig.run("config", "reset", "summary.model")
    #expect(reset.stdout == "summary.model = gpt-6-luna (default)\n")
    _ = await rig.run("config", "reset", "summary.provider")
    #expect(await rig.config.load().summary == SummarySettings())
  }

  @Test func theJSONKeepsItsFieldsAndAddsTheFacts() async throws {
    let rig = CLIRig()
    await configured(rig)
    for id in ["a", "b", "c"] { await shown(rig, id: id) }
    let result = await rig.run("summary", "--since", "1h", "--json")
    #expect(result.exit == .success, "\(result.stderr)")
    let document = try result.json()
    #expect(
      Set(document.keys).isSuperset(of: [
        "since", "count", "source", "summary", "failure", "open", "recovered", "rest",
      ]))
    #expect(document["count"] as? Int == 3)
    #expect(document["source"] as? String == "model")
    #expect((document["summary"] as? String)?.hasSuffix("\n✦ summary") == true)
    #expect(document["failure"] is NSNull)
    #expect((document["rest"] as? [Any])?.count == 3)
    #expect(await rig.summarizer.calls.count == 1)
  }

  @Test(arguments: [false, true])
  func aSavedKeyNeverReachesAnotherEndpoint(reset: Bool) async {
    let rig = CLIRig()
    await configured(rig)
    if reset { _ = await rig.run("config", "reset", "summary.endpoint") }
    let moved = await rig.run("config", "set", "summary.endpoint", "https://other.example.com")
    #expect(moved.exit == .success, "\(moved.stderr)")
    #expect(moved.stderr.contains("another endpoint"))
    let test = await rig.run("summary", "--test")
    #expect(test.stderr.contains("another endpoint"), "\(test.stderr)")
    #expect(await rig.summarizer.calls.isEmpty)
    let status = await rig.run("config", "summary-key")
    #expect(status.stdout.contains("A key is stored for another endpoint."))
  }

  @Test func theEngineDecidesWhoWritesTheLine() async throws {
    let rig = CLIRig()
    await configured(rig)
    for id in ["a", "b", "c"] { await shown(rig, id: id) }
    #expect(await rig.run("config", "set", "summary.engine", "device").exit == .success)
    #expect(await rig.run("summary").stdout.hasSuffix("\n✦ written here\n"))
    #expect(await rig.run("config", "set", "summary.engine", "counts").exit == .success)
    let document = try await rig.run("summary", "--json").json()
    #expect(document["source"] as? String == "deterministic")
    #expect(await rig.summarizer.calls.isEmpty)
    #expect(await rig.deviceSummarizer.calls.count == 1)
  }

  @Test func aFailingModelLeavesTheFactsAndItsReason() async throws {
    let rig = CLIRig()
    await configured(rig)
    for id in ["a", "b", "c"] { await shown(rig, id: id) }
    await rig.summarizer.setOutcome(.failure(.unauthorized))
    let result = await rig.run("summary", "--json")
    #expect(result.exit == .success)
    let document = try result.json()
    #expect(document["source"] as? String == "deterministic")
    #expect(document["failure"] is String)
    #expect((document["summary"] as? String)?.contains("✦") == false)
  }

  @Test func theTextShowsTheTitleAndTheFacts() async {
    let rig = CLIRig()
    await configured(rig)
    for id in ["a", "b", "c"] { await shown(rig, id: id, priority: 5) }
    let result = await rig.run("summary")
    #expect(result.stdout.hasPrefix("While you were away\n3 open · 3 messages since "))
    #expect(result.stdout.contains("\nOpen: Ta (ci, "))
    #expect(await rig.summarizer.calls.isEmpty)
  }

  @Test func theWindowIsTheGivenDuration() async throws {
    let rig = CLIRig()
    await shown(rig, id: "recent", age: 600)
    await shown(rig, id: "old", age: 3 * 3600)
    let document = try await rig.run("summary", "--since", "1h", "--json").json()
    #expect(document["count"] as? Int == 1)
    let wider = try await rig.run("summary", "--since", "1d", "--json").json()
    #expect(wider["count"] as? Int == 2)
  }

  @Test func messagesThatWereNeverShownDoNotCount() async throws {
    let rig = CLIRig()
    await rig.add("ci", id: "held", age: 60)
    let document = try await rig.run("summary", "--json").json()
    #expect(document["count"] as? Int == 0)
    #expect(document["source"] as? String == "none")
  }

  @Test func aBadWindowIsAUsageError() async {
    let result = await CLIRig().run("summary", "--since", "soon")
    #expect(result.exit == .usage)
  }

  @Test func theTestSendsOneRequestAndPrintsTheAnswer() async throws {
    let rig = CLIRig()
    await configured(rig)
    let result = await rig.run("summary", "--test", "--json")
    #expect(result.exit == .success, "\(result.stderr)")
    let document = try result.json()
    #expect(document["ok"] as? Bool == true)
    #expect(await rig.summarizer.calls.count == 1)
  }

  @Test func theTestWithoutAKeyExplainsWhatToDo() async {
    let rig = CLIRig()
    await configured(rig, key: nil)
    let result = await rig.run("summary", "--test")
    #expect(result.exit == .runtime)
    #expect(result.stderr.contains("config summary-key set"))
    #expect(await rig.summarizer.calls.isEmpty)
  }

  @Test func theTestWithoutAnEndpointExplainsWhatToDo() async {
    let result = await CLIRig().run("summary", "--test")
    #expect(result.exit == .runtime)
    #expect(result.stderr.contains("config set summary.provider"))
  }

  @Test func theTestShowsTheEndpointsError() async {
    let rig = CLIRig()
    await configured(rig)
    await rig.summarizer.setOutcome(.failure(.unauthorized))
    let result = await rig.run("summary", "--test")
    #expect(result.exit == .auth)
  }

  @Test func withoutAnyHistoryTheAnswerIsEmptyNotAnError() async throws {
    var rig = CLIRig()
    rig.historyAbsent = true
    let result = await rig.run("summary", "--json")
    #expect(result.exit == .success)
    #expect(try result.json()["count"] as? Int == 0)
  }
}

@Suite struct ConfigSummaryTests {
  @Test func everyKeyIsSetAndReadBack() async {
    let rig = CLIRig()
    for (key, value) in [
      ("summary.enabled", "on"), ("summary.endpoint", "https://gw.example.com/anthropic/"),
      ("summary.model", "haiku"), ("summary.minAwayMinutes", "30"),
    ] {
      let result = await rig.run("config", "set", key, value)
      #expect(result.exit == .success, "\(key): \(result.stderr)")
    }
    let summary = await rig.config.load().summary
    #expect(
      summary
        == SummarySettings(
          enabled: true, endpoint: "https://gw.example.com/anthropic", model: "haiku",
          minAwayMinutes: 30))
    let got = await rig.run("config", "get", "summary.endpoint")
    #expect(got.stdout == "summary.endpoint = https://gw.example.com/anthropic\n")
  }

  @Test func resetRestoresTheDefaultAndClearsTheEndpoint() async {
    let rig = CLIRig()
    _ = await rig.run("config", "set", "summary.endpoint", "https://gw.example.com")
    _ = await rig.run("config", "set", "summary.model", "haiku")
    _ = await rig.run("config", "reset", "summary.endpoint")
    _ = await rig.run("config", "reset", "summary.model")
    #expect(await rig.config.load().summary == SummarySettings())
  }

  @Test(arguments: [
    ("summary.enabled", "maybe"), ("summary.engine", "cloud"), ("summary.endpoint", "gateway"),
    ("summary.model", " "),
    ("summary.minAwayMinutes", "-1"), ("summary.minAwayMinutes", "10081"),
  ]) func badValuesAreUsageErrors(key: String, value: String) async {
    let rig = CLIRig()
    let result = await rig.run("config", "set", key, value)
    #expect(result.exit == .usage, "\(key)")
    #expect(await rig.config.load().summary == SummarySettings())
  }

  @Test func plainHttpIsRefusedWithoutTheOptIn() async {
    let rig = CLIRig()
    let refused = await rig.run("config", "set", "summary.endpoint", "http://gw.example.com")
    #expect(refused.exit == .runtime)
    #expect(await rig.config.load().summary.endpoint == nil)
    _ = await rig.run("config", "set", "allowInsecure", "on")
    let allowed = await rig.run("config", "set", "summary.endpoint", "http://gw.example.com")
    #expect(allowed.exit == .success)
  }

  @Test func theKeyIsReadFromStdinAndStaysOutOfTheConfig() async throws {
    var rig = CLIRig()
    rig.stdin = Data(" sk-secret\n".utf8)
    let result = await rig.run("config", "summary-key", "set")
    #expect(result.exit == .success, "\(result.stderr)")
    #expect(await rig.summaryKeys.token() == "sk-secret")
    #expect(!result.stdout.contains("sk-secret"))
    #expect(await rig.secrets.token() == "tk_secret")
    let file = try #require(
      String(bytes: try await rig.config.load().serialized(), encoding: .utf8))
    #expect(!file.contains("sk-secret"))
    let status = try await rig.run("config", "summary-key", "--json").json()
    #expect(status["stored"] as? Bool == true)
  }

  @Test func aKeyFromATerminalOrNothingIsAUsageError() async {
    var rig = CLIRig()
    rig.terminal = Terminal(stdinIsTTY: true, stdoutIsTTY: true)
    #expect(await rig.run("config", "summary-key", "set").exit == .usage)
    rig.terminal = Terminal(stdinIsTTY: false, stdoutIsTTY: false)
    rig.stdin = Data("\n".utf8)
    #expect(await rig.run("config", "summary-key", "set").exit == .usage)
    #expect(await rig.summaryKeys.token() == nil)
  }

  @Test func statusDoesNotCountTheEnvironmentKeyAsStored() async throws {
    var rig = CLIRig()
    let base = rig.summaryKeys
    rig.adjust = { $0.summaryKeys = EnvironmentSecretStore(override: "from-env", base: base) }
    let status = try await rig.run("config", "summary-key", "--json").json()
    #expect(status["stored"] as? Bool == false)
    let text = await rig.run("config", "summary-key")
    #expect(text.stdout.contains("NTFY_SUMMARY_KEY"))
    #expect(!text.stdout.contains("from-env"))
  }

  @Test(arguments: [("from-env", true), ("", false)])
  func anUnreadableKeychainStillSaysWhichKeyThisRunUses(key: String, noted: Bool) async {
    var rig = CLIRig()
    rig.adjust = { $0.summaryKeys = EnvironmentSecretStore(override: key, base: LockedKeys()) }
    let result = await rig.run("config", "summary-key")
    #expect(result.exit == .appUnavailable)
    #expect(result.stderr.contains("NTFY_SUMMARY_KEY") == noted, "\(result.stderr)")
    #expect(!result.stderr.contains("No key stored"))
    #expect(!result.stderr.contains("from-env"))
    #expect(result.stdout.isEmpty)
  }

  @Test func clearRemovesTheKey() async {
    let rig = CLIRig()
    await rig.summaryKeys.setToken("sk")
    #expect(await rig.run("config", "summary-key", "clear").exit == .success)
    #expect(await rig.summaryKeys.token() == nil)
  }

  @Test func clearWithNoStoredKeySaysSo() async throws {
    let rig = CLIRig()
    let result = await rig.run("config", "summary-key", "clear")
    #expect(result.exit == .success, "\(result.stderr)")
    #expect(result.stdout.contains("No key was stored."))
    #expect(!result.stdout.contains("Key removed."))
    let document = try await rig.run("config", "summary-key", "clear", "--json").json()
    #expect(document["stored"] as? Bool == false)
  }

  @Test func theEnvironmentKeyWinsOverTheKeychainForARun() async throws {
    let base = InMemorySecretStore(token: "stored")
    let store = EnvironmentSecretStore(override: "from-env", base: base)
    #expect(try await store.token() == "from-env")
    try await store.setToken("new")
    #expect(await base.token() == "new")
    #expect(try await EnvironmentSecretStore(override: nil, base: base).token() == "new")
    #expect(try await EnvironmentSecretStore(override: "", base: base).token() == "new")
  }
}

private struct LockedKeys: SecretStore {
  func token() throws(NtfyError) -> String? { throw .permissionDenied }
  func setToken(_ token: String) throws(NtfyError) { throw .permissionDenied }
  func deleteToken() throws(NtfyError) -> Bool { throw .permissionDenied }
}
