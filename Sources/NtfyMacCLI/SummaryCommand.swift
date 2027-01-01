import ArgumentParser
import Foundation
import NtfyCore

/// What `summary` prints.
struct SummaryReport: Encodable, Sendable {
  let since: Date
  let count: Int
  /// `deterministic`, `model` when the text ends with a model's line, or `none` when there was
  /// nothing to summarize.
  let source: String
  let summary: String
  /// Why the line of a model that was asked is missing.
  let failure: String?
  let open: [GlanceReport.Group]
  let recovered: [GlanceReport.Group]
  let rest: [GlanceReport.Group]

  init(since: Date, digest: AwayDigest) {
    self.since = since
    count = digest.count
    summary = digest.text
    switch digest.extraLine {
    case .notAsked: (source, failure) = ("deterministic", nil)
    case .written: (source, failure) = ("model", nil)
    case .missing(let reason): (source, failure) = ("deterministic", reason)
    }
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
      messages that were shown as notifications. With three or more kinds of routine message,
      summary.engine decides who writes one more line about them, marked ✦: the summary endpoint,
      the model of this Mac or nobody. Nothing is posted. --test sends one tiny request to the
      summary endpoint (see config summary-key) and prints the model's answer; NTFY_SUMMARY_KEY
      replaces the stored key for this run.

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
    guard digest.count > 0 else { return report(nothing, out) }
    let full = await digest.addingLine(clock: environment.clock) {
      // The facts stand without the key, so a refused read only says why it was not used.
      await environment.summarizers.summarizer(for: config) {
        out.note("No summary key used: \($0.cliMessage)")
      }
    }
    if case .missing(let reason) = full.extraLine { out.note("No extra line: \(reason).") }
    report(SummaryReport(since: start, digest: full), out)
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
        "No endpoint. Pick a provider: ntfy-mac config set summary.provider anthropic")
    }
    guard
      let summarizer = await environment.summarizers.summarizer(
        for: config.summary, allowInsecure: config.allowInsecure)
    else {
      // A key that cannot be read is that error, not a missing key.
      let saved = try await environment.summaryKeys.summaryKey()
      let elsewhere = saved.map { !$0.belongs(to: endpoint) } ?? false
      throw CLIFailure.runtime(
        "summary-not-configured",
        (elsewhere ? "The saved key is for another endpoint." : "No usable key or endpoint.")
          + " Store the key: ntfy-mac config summary-key set")
    }
    let reply = try await summarizer.line(SummaryPrompt.sample(now: environment.clock.now()))
    let report = SummaryTestReport(ok: true, model: config.summary.model, reply: reply)
    let asked = report.model.isEmpty ? "" : " (\(report.model))"
    out.result(report, text: "OK\(asked): \(reply)")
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
    let saved: SummaryKey?
    do {
      saved = try await environment.storedSummaryKeys.summaryKey()
    } catch {
      if overridden { out.note(usingOverride) }
      throw error
    }
    let stored = saved != nil
    var text = stored ? "A key is stored." : "No key stored."
    let endpoint = try? await environment.config.load().summary.endpoint
    if let saved, !saved.belongs(to: endpoint) { text = "A key is stored for another endpoint." }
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
    let endpoint = try await environment.config.loadChecked().summary.endpoint
    try await environment.summaryKeys.setSummaryKey(key, for: endpoint)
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

  var isRunOnly: Bool { override?.isEmpty == false }

  func token() async throws(NtfyError) -> String? {
    if let override, !override.isEmpty { return override }
    return try await base.token()
  }

  func setToken(_ token: String) async throws(NtfyError) { try await base.setToken(token) }
  @discardableResult
  func deleteToken() async throws(NtfyError) -> Bool { try await base.deleteToken() }
}

extension CLIEnvironment {
  /// The Keychain itself, past an `NTFY_SUMMARY_KEY` override.
  var storedSummaryKeys: any SecretStore {
    (summaryKeys as? EnvironmentSecretStore)?.base ?? summaryKeys
  }

  /// Run before `summary.endpoint` changes: the saved key stays with its origin, and a change
  /// that leaves it behind says so.
  func keepSummaryKey(movingTo endpoint: String?, _ out: Output) async throws {
    let old = try await config.loadChecked().summary.endpoint
    try await storedSummaryKeys.keepSummaryKey(at: old, movingTo: endpoint)
    await noteSummaryKeyElsewhere(endpoint, out)
  }

  /// The same before `summary.provider` changes; nil is its reset. A key that names no address
  /// yet stays with the provider it was stored under.
  func keepSummaryKey(selecting provider: SummaryProvider?, _ out: Output) async throws {
    let old = try await config.loadChecked().summary
    var new = old
    if let provider { new.select(provider) } else { new.resetProvider() }
    try await storedSummaryKeys.keepSummaryKey(from: old, to: new)
    if new.provider.takesKey { await noteSummaryKeyElsewhere(new.endpoint, out) }
  }

  private func noteSummaryKeyElsewhere(_ endpoint: String?, _ out: Output) async {
    // Only a note: a Keychain that cannot be read was already refused above where it matters.
    if let saved = try? await storedSummaryKeys.summaryKey(), !saved.belongs(to: endpoint) {
      out.note(
        "The saved summary key is for another endpoint and is not sent to this one. "
          + "Store its key: ntfy-mac config summary-key set")
    }
  }

  var summarizers: SummarizerProvider {
    SummarizerProvider(keys: summaryKeys, make: summarizerMake, device: deviceSummarizer)
  }
}
