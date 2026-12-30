import ArgumentParser
import Foundation
import NtfyCore

/// What `summary` prints.
struct SummaryReport: Encodable, Sendable {
  let since: Date
  let count: Int
  /// `deterministic`, or `none` when there was nothing to summarize.
  let source: String
  let summary: String
  /// Why a model's text is missing. No model is asked, so it is always null.
  let failure: String?
  let open: [GlanceReport.Group]
  let recovered: [GlanceReport.Group]
  let rest: [GlanceReport.Group]

  init(since: Date, digest: AwayDigest) {
    self.since = since
    count = digest.count
    source = "deterministic"
    summary = digest.text
    failure = nil
    open = digest.glance.open.map(GlanceReport.Group.init)
    recovered = digest.glance.recovered.map(GlanceReport.Group.init)
    rest = digest.glance.rest.map(GlanceReport.Group.init)
  }

  init(since: Date, nothing summary: String) {
    self.since = since
    count = 0
    source = "none"
    self.summary = summary
    failure = nil
    open = []
    recovered = []
    rest = []
  }

  private enum CodingKeys: String, CodingKey {
    case since, count, source, summary, failure, open, recovered, rest
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(since, forKey: .since)
    try container.encode(count, forKey: .count)
    try container.encode(source, forKey: .source)
    try container.encode(summary, forKey: .summary)
    try container.encode(failure, forKey: .failure)
    try container.encode(open, forKey: .open)
    try container.encode(recovered, forKey: .recovered)
    try container.encode(rest, forKey: .rest)
  }

  var text: String {
    count > 0 ? "\(AwayDigest.title)\n\(summary)" : summary
  }
}

struct SummaryTestReport: Encodable, Sendable {
  let ok: Bool  // swiftlint:disable:this identifier_name
  let model: String
  let reply: String
}

/// The same digest the app posts when you return, printed instead of posted.
struct SummaryCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "summary",
    abstract: "Summarize the notifications of a time window, as the away digest does.",
    discussion: """
      Reads the history read-only and prints what the away digest says about the time since
      --since (default 1h): what is open, what recovered and how much else came. The count is the
      messages that were shown as notifications. No model is asked and nothing is posted. --test
      sends one tiny request to the summary endpoint (see config summary-key) and prints the
      model's answer; NTFY_SUMMARY_KEY replaces the stored key for this run.

        ntfy-mac summary --since 1h
        ntfy-mac summary --test
      """)

  @Option(name: .long, help: "Start of the window: a duration such as 2h, or an ISO 8601 time.")
  var since = "1h"
  @Flag(name: .long, help: "Send one tiny request to the endpoint instead of summarizing.")
  var test = false
  @OptionGroup var output: OutputOptions

  func validate() throws {
    guard TimePoint.parse(since, now: Date()) != nil else {
      throw ValidationError("--since must be a duration such as 2h, or an ISO 8601 time.")
    }
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    if test {
      try await runTest(try await environment.config.loadChecked(), environment, out)
      return
    }
    let config = try await environment.historyConfig()
    let now = environment.clock.now()
    guard let start = TimePoint.parse(since, now: now) else { return }
    let nothing = SummaryReport(since: start, nothing: "No notified messages since \(since).")
    guard let inbox = try await environment.openHistory() else { return report(nothing, out) }
    let digest = try await DigestBuilder(inbox: inbox).digest(
      since: start, config: config, now: now, calendar: .autoupdatingCurrent)
    report(digest.count > 0 ? SummaryReport(since: start, digest: digest) : nothing, out)
  }

  private func report(_ report: SummaryReport, _ out: Output) {
    out.result(report, text: report.text)
  }

  private func runTest(
    _ config: Config, _ environment: CLIEnvironment, _ out: Output
  ) async throws {
    guard let endpoint = config.summary.endpoint else {
      throw CLIFailure.runtime(
        "summary-not-configured",
        "No endpoint. Set one: ntfy-mac config set summary.endpoint https://api.anthropic.com")
    }
    guard
      let summarizer = await environment.summarizers.summarizer(
        endpoint: endpoint, model: config.summary.model, allowInsecure: config.allowInsecure)
    else {
      throw CLIFailure.runtime(
        "summary-not-configured",
        "No usable key or endpoint. Store the key: ntfy-mac config summary-key set")
    }
    let sample = DigestEntry(
      topic: "test", priority: 3, time: environment.clock.now(), title: "Test",
      body: "ntfy-mac checks that the summary endpoint answers.")
    let reply = try await summarizer.summarize([sample])
    let report = SummaryTestReport(ok: true, model: config.summary.model, reply: reply)
    out.result(report, text: "OK (\(report.model)): \(reply)")
  }
}

struct ConfigSummaryKeyCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "summary-key", abstract: "Store or remove the API key of the summary endpoint.",
    discussion: """
      The key lives in the Keychain, never in config.json. `set` reads it from stdin so it stays
      out of the shell history and the process list.

        printf %s "$KEY" | ntfy-mac config summary-key set
        ntfy-mac config summary-key clear
      """,
    subcommands: [SummaryKeySet.self, SummaryKeyClear.self])

  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let override = environment.summaryKeys as? EnvironmentSecretStore
    let overridden = override?.override?.isEmpty == false
    let usingOverride = "This run uses the key from NTFY_SUMMARY_KEY."
    let stored: Bool
    do {
      stored = try await (override?.base ?? environment.summaryKeys).token() != nil
    } catch {
      if overridden { out.note(usingOverride) }
      throw error
    }
    var text = stored ? "A key is stored." : "No key stored."
    if overridden { text += " " + usingOverride }
    out.result(SummaryKeyReport(stored: stored), text: text)
  }
}

struct SummaryKeyReport: Encodable, Sendable {
  let stored: Bool
}

struct SummaryKeySet: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "set", abstract: "Store the key read from stdin.")

  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    guard !environment.terminal.stdinIsTTY else {
      throw CLIFailure.usage(
        "The key is read from stdin: printf %s \"$KEY\" | ntfy-mac config summary-key set")
    }
    let key =
      String(bytes: environment.readStandardInput(), encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !key.isEmpty else { throw CLIFailure.usage("No key on stdin.") }
    try await environment.summaryKeys.setToken(key)
    out.result(SummaryKeyReport(stored: true), text: "Key stored in the Keychain.")
  }
}

struct SummaryKeyClear: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "clear", abstract: "Remove the stored key.")

  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let removed = try await environment.summaryKeys.deleteToken()
    out.result(
      SummaryKeyReport(stored: false), text: removed ? "Key removed." : "No key was stored.")
  }
}

/// The Keychain key, unless `NTFY_SUMMARY_KEY` is set: for a host without a usable Keychain and
/// for one-off runs. Writes always go to the Keychain.
struct EnvironmentSecretStore: SecretStore {
  let override: String?
  let base: any SecretStore

  func token() async throws(NtfyError) -> String? {
    if let override, !override.isEmpty { return override }
    return try await base.token()
  }

  func setToken(_ token: String) async throws(NtfyError) { try await base.setToken(token) }
  @discardableResult
  func deleteToken() async throws(NtfyError) -> Bool { try await base.deleteToken() }
}

extension CLIEnvironment {
  var summarizers: SummarizerProvider {
    SummarizerProvider(keys: summaryKeys, make: summarizerMake)
  }
}
