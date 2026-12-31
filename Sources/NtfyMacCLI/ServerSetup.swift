import Foundation
import NtfyCore
import NtfyIPC

/// Tests the connection, then saves the URL to the config and the token, if any, to the Keychain.
struct ServerSetup {
  let environment: CLIEnvironment
  let out: Output

  struct Report: Encodable, Sendable {
    let url: String
    let topics: [String]
    /// Whether the app answered after the config was saved.
    let appRunning: Bool
  }

  /// - Throws: the server's `NtfyError` (unauthorized, unreachable, ...) or a `storage` one for a
  ///   config that cannot be read, both before anything is saved. When the config cannot be
  ///   written, the Keychain gets its previous token back.
  func connect(url: URL, token: String) async throws -> Report {
    let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    let stored = try await environment.config.loadChecked()
    let previous = try await environment.secrets.token()
    out.note("Testing connection...")
    let source = environment.topicSource(url, token, stored.allowInsecure)
    let topics = try await source.subscribedTopics()
    // Keychain first: the running app reloads on the file and reads the token then.
    try await environment.secrets.setToken(token)
    let address = url.absoluteString
    do {
      try await environment.config.update { config in
        config.url = address
        config.token = nil
        config.anonymous = false
      }
    } catch {
      await restore(previous)
      throw error
    }
    return Report(url: address, topics: topics, appRunning: await startApp())
  }

  /// Connects without an account. A token always wins over that choice, and would go to the new
  /// server, so a present one ends this before any request or write unless `forgetToken` is set.
  /// It is deleted only after the test passed and comes back when the config cannot be written.
  func connectPublic(url: URL, topics: [String], forgetToken: Bool) async throws -> Report {
    guard environment.variables["NTFY_TOKEN"]?.isEmpty != false else {
      throw CLIFailure.tokenPresent(
        "NTFY_TOKEN is set and would be sent to the server. Unset it first.")
    }
    let stored = try await environment.config.loadChecked()
    let previous = try await environment.secrets.token()
    let storedToken = ConfigResolver.token(
      config: stored, keychainToken: previous, environment: ConfigEnvironment())
    guard storedToken == nil || forgetToken else {
      throw CLIFailure.tokenPresent(
        "A token is stored and would be sent to the server. Add --forget-token to delete it.")
    }
    let wanted = Self.adding(topics, to: stored.extraTopics)
    guard !wanted.isEmpty else { throw CLIFailure.usage("Name a topic to read: --topic <topic>.") }
    out.note("Testing connection...")
    let address = url.absoluteString
    let readable = try await testPublic(address, topics: wanted)
    if previous != nil { _ = try await environment.secrets.deleteToken() }
    do {
      try await environment.config.update { config in
        config.url = address
        config.token = nil
        config.anonymous = true
        config.extraTopics = Self.adding(topics, to: config.extraTopics)
      }
    } catch {
      if previous != nil { await restore(previous) }
      throw error
    }
    return Report(url: address, topics: readable, appRunning: await startApp())
  }

  private static func adding(_ topics: [String], to existing: [String]) -> [String] {
    topics.reduce(into: existing) { if !$0.contains($1) { $0.append($1) } }
  }

  private func testPublic(_ address: String, topics: [String]) async throws -> [String] {
    let result = await environment.serverTester().testPublic(url: address, topics: topics)
    if let failure = result.failure { throw failure }
    guard case .ok(let readable) = result else { return [] }
    return readable
  }

  /// Whether a token would be sent along, wherever it comes from.
  func hasToken() async throws(NtfyError) -> Bool {
    let stored = try await environment.config.loadChecked()
    let keychain = try await environment.secrets.token()
    return ConfigResolver.token(
      config: stored, keychainToken: keychain,
      environment: ConfigEnvironment(environment.variables)) != nil
  }

  private func restore(_ previous: String?) async {
    do throws(NtfyError) {
      if let previous {
        try await environment.secrets.setToken(previous)
      } else {
        try await environment.secrets.deleteToken()
      }
    } catch {
      out.note("Could not restore the previous token in the Keychain: \(error.cliMessage)")
    }
  }

  /// The app watches the config, so a running one picks the change up; a stopped one is started.
  /// Not being able to start it does not fail the setup.
  private func startApp() async -> Bool {
    do {
      _ = try await environment.app.send(
        Request(id: UUID().uuidString, command: .ping), launch: true)
      return true
    } catch {
      out.note("The ntfy-mac app is not running. Start it with: ntfy-mac start")
      return false
    }
  }
}

extension ServerTestResult {
  /// The error a command ends with; nil for a passed test.
  var failure: (any Error)? {
    switch self {
    case .ok: nil
    case .needsSignIn(let topic):
      CLIFailure(
        code: "unauthorized", message: "\(topic): This topic needs a sign-in.", exit: .auth)
    case .unauthorized: NtfyError.unauthorized
    case .rateLimited: NtfyError.rateLimited(retryAfter: nil)
    case .unreachable: NtfyError.serverUnreachable
    case .insecure: NtfyError.insecureServer
    case .redirected: NtfyError.redirected
    case .invalid(let reason): CLIFailure.runtime("invalid-response", reason)
    }
  }
}

/// The interactive flow: ask, test, offer a retry.
struct SetupWizard {
  let setup: ServerSetup
  let prompter: any Prompting
  let out: Output

  func run() async throws -> ServerSetup.Report {
    out.note("ntfy-mac setup\nConfigure your ntfy server credentials.\n")
    while true {
      guard let rawURL = prompter.ask("ntfy server URL", default: nil), !rawURL.isEmpty else {
        throw CLIFailure.runtime("setup-cancelled", "Setup cancelled.")
      }
      let url: URL
      do {
        url = try ServerURL.parse(rawURL)
      } catch let failure as CLIFailure {
        out.note("\(failure.message)\n")
        continue
      }
      out.note("  Get your token at \(url.absoluteString)/account -> Access Tokens")
      let token = prompter.askSecret("Auth token")
      var topics: [String] = []
      if token?.isEmpty != false {
        // A stored token must not go to the URL just typed, so only none at all leads on.
        guard token != nil, try await !setup.hasToken(),
          confirm("Use public topics without an account? (y/n)", default: "n")
        else {
          out.note("Token is required.\n")
          continue
        }
        guard let asked = try await askTopics() else { continue }
        topics = asked
      }
      do {
        if let token, !token.isEmpty { return try await setup.connect(url: url, token: token) }
        return try await setup.connectPublic(url: url, topics: topics, forgetToken: false)
      } catch let error as NtfyError {
        // Local state is broken; asking the server again would not help.
        if case .storage = error { throw error }
        try offerRetry(error, message: error.cliMessage)
      } catch let failure as CLIFailure
        where ["unauthorized", "invalid-response"].contains(failure.code)
      {
        try offerRetry(failure, message: failure.message)
      }
    }
  }

  private func confirm(_ question: String, default answer: String) -> Bool {
    let reply = prompter.ask(question, default: answer)?.lowercased()
    return reply == "y" || reply == "yes"
  }

  private func offerRetry(_ error: any Error, message: String) throws {
    out.note("Connection failed: \(message)\n")
    guard confirm("Retry? (y/n)", default: "y") else { throw error }
  }

  /// The topics to read without an account; the ones already typed are the default. Nil after
  /// saying why the answer cannot be used.
  private func askTopics() async throws(NtfyError) -> [String]? {
    let typed = try await setup.environment.config.loadChecked().extraTopics
    let answer = prompter.ask(
      "Topics to read (comma separated)",
      default: typed.isEmpty ? nil : typed.joined(separator: ", "))
    let names = (answer ?? "").split { $0 == "," || $0.isWhitespace }.map(String.init)
    if let invalid = names.first(where: { !TopicResolver.isValid($0) }) {
      out.note("Invalid topic name: \(invalid)\n")
      return nil
    }
    guard !names.isEmpty else {
      out.note("Name at least one topic.\n")
      return nil
    }
    return names
  }
}
