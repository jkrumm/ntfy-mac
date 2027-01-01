import Foundation
import NtfyCore
import NtfyPlatform
import NtfyStore

/// Opens the history database for the CLI. Reads never need the app; the one write the CLI does
/// itself (marking a message read) goes through `writer`.
protocol HistoryOpening: Sendable {
  /// Read-only; nil when the app has not created a database yet (an empty history, not an error).
  func reader(server: String) throws(NtfyError) -> (any HistoryInbox)?
  /// Opens for writing. Call it only after `reader` succeeded, so the schema is known to be good.
  func writer(server: String) throws(NtfyError) -> any HistoryInbox
}

/// The SQLite file in the app's data directory. The writer is safe next to the running app: the
/// database is in WAL mode and `SQLiteHistoryStore.open` sets a 5 s busy timeout, so a one-row
/// `UPDATE` waits for the app's writes instead of failing.
struct SQLiteHistoryOpener: HistoryOpening {
  let database: URL

  func reader(server: String) throws(NtfyError) -> (any HistoryInbox)? {
    guard FileManager.default.fileExists(atPath: database.path) else { return nil }
    return try SQLiteHistoryStore.openReadOnly(
      at: database, server: server, clock: SystemClock())
  }

  func writer(server: String) throws(NtfyError) -> any HistoryInbox {
    try SQLiteHistoryStore.open(at: database, server: server, clock: SystemClock())
  }
}

extension CLIEnvironment {
  /// `NTFY_URL`, nil when unset or empty.
  var serverVariable: String? {
    variables["NTFY_URL"].flatMap { $0.isEmpty ? nil : $0 }
  }

  /// The config as the history commands read it. Without `NTFY_URL` the file alone names the
  /// server, so one that cannot be read is an error rather than an empty history.
  func historyConfig() async throws(NtfyError) -> Config {
    serverVariable == nil ? try await config.loadChecked() : try await config.load()
  }

  /// The configured address: the file, then `NTFY_URL`, as the app resolves it.
  private func serverAddress(in config: Config) -> String? {
    [config.url, serverVariable].compactMap { $0 }.first { !$0.isEmpty }
  }

  /// The origin of the configured server. Nil when no usable URL is configured.
  func configuredServer() async throws(NtfyError) -> String? {
    guard let raw = serverAddress(in: try await historyConfig()) else { return nil }
    return Self.origin(of: raw)
  }

  /// The key the history rows are stored under: the configured origin, or the app's local one
  /// while the app counts as not configured. Nil when the address is unusable.
  func historyServer() async throws(NtfyError) -> String? {
    let stored = try await historyConfig()
    guard let raw = serverAddress(in: stored), await !isNotConfigured(stored) else {
      return ServerOrigin.local
    }
    return Self.origin(of: raw)
  }

  /// The app's own rule (`ConfigResolver`). An unreadable Keychain or an unusable value is not
  /// "not configured": the history then stays with the address, which over SSH (locked Keychain)
  /// is where a set-up app stores. It never waits on the Keychain's dialog: the app saved the
  /// token, so macOS asks before the CLI reads it, and nobody may be there to answer.
  private func isNotConfigured(_ config: Config) async -> Bool {
    do {
      let resolution = try ConfigResolver.resolve(
        config: config, keychainToken: try await secrets.serverTokenWithoutAsking(),
        environment: ConfigEnvironment(variables))
      // Without a token for the address the app runs its local pipeline too.
      switch resolution {
      case .notConfigured, .tokenNeeded: return true
      case .configured: return false
      }
    } catch {
      return false
    }
  }

  private static func origin(of raw: String) -> String? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasSuffix("/") { text.removeLast() }
    guard let url = URL(string: text), url.scheme != nil, url.host() != nil else { return nil }
    return ServerOrigin.key(for: url)
  }

  /// The read-only history, nil when there is none yet.
  func openHistory() async throws(NtfyError) -> (any HistoryInbox)? {
    guard let server = try await historyServer() else { return nil }
    return try history.reader(server: server)
  }

  /// Opens the history on first use and again on every call until it exists, for commands that
  /// wait for the app to create it.
  func historyFeed() -> HistoryFeed {
    let environment = self
    return HistoryFeed { () async throws(NtfyError) -> (any HistoryInbox)? in
      try await environment.openHistory()
    }
  }
}

actor HistoryFeed {
  private let opener: @Sendable () async throws(NtfyError) -> (any HistoryInbox)?
  private var opened: (any HistoryInbox)?

  init(open: @escaping @Sendable () async throws(NtfyError) -> (any HistoryInbox)?) {
    self.opener = open
  }

  func inbox() async throws(NtfyError) -> (any HistoryInbox)? {
    if let opened { return opened }
    opened = try await opener()
    return opened
  }
}
