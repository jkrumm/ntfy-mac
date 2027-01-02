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
    /// Topics of the previous server that were not carried over to this one.
    let droppedTopics: [String]
    /// Whether the app answered after the config was saved.
    let appRunning: Bool
  }

  /// Also adds `topics` to the ones read.
  ///
  /// - Throws: the server's `NtfyError` (unauthorized, unreachable, ...) or a `storage` one for a
  ///   config that cannot be read, both before anything is saved. When the config cannot be
  ///   written, the Keychain gets its previous token back, if that one could be read.
  func connect(
    url: URL, token: String, topics added: [String] = [], keepTopics: Bool
  ) async throws -> Report {
    let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    let stored = try await environment.config.loadChecked()
    let previous = await previousToken()
    out.note("Testing connection...")
    let source = environment.topicSource(url, token, stored.allowInsecure)
    let served = try await source.subscribedTopics()
    let dropped = stored.topicsDropped(by: url, keepingTopics: keepTopics, adding: added)
    // Keychain first: the running app reloads on the file and reads the token then.
    let address = url.absoluteString
    try await environment.secrets.setToken(token, for: address)
    do {
      try await environment.config.update { config in
        config.move(to: url, keepingTopics: keepTopics)
        config.addTopics(added)
        config.token = nil
        config.anonymous = false
      }
    } catch {
      await restore(previous)
      throw error
    }
    return Report(
      url: address, topics: served.addingTopics(added), droppedTopics: dropped,
      appRunning: await startApp())
  }

  /// Connects without an account (`PublicServerSetup`), in the command line's words.
  func connectPublic(
    url: URL, topics: [String], forgetToken: Bool, keepTopics: Bool
  ) async throws -> Report {
    let setup = PublicServerSetup(
      config: environment.config, secrets: environment.secrets, tester: environment.serverTester())
    let connected: PublicServerSetup.Connected
    do throws(PublicServerSetup.Refusal) {
      connected = try await setup.connect(
        url: url, adding: topics, removeToken: forgetToken,
        environmentToken: environment.variables["NTFY_TOKEN"], keepTopics: keepTopics,
        willTest: { [out] in out.note("Testing connection...") })
    } catch {
      throw failure(for: error)
    }
    return Report(
      url: url.absoluteString, topics: connected.topics, droppedTopics: connected.dropped,
      appRunning: await startApp())
  }

  private func failure(for refusal: PublicServerSetup.Refusal) -> any Error {
    switch refusal {
    case .environmentToken:
      return CLIFailure.tokenPresent(
        "NTFY_TOKEN is set and would be sent to the server. Unset it first.")
    case .tokenStored:
      return CLIFailure.tokenPresent(
        "A token is stored and would be sent to the server. Add --forget-token to delete it.")
    case .noTopic(let dropped):
      guard !dropped.isEmpty else {
        return CLIFailure.usage("Name a topic to read: --topic <topic>.")
      }
      return CLIFailure.usage(
        "Topics of the previous server are not carried over: \(dropped.joined(separator: ", ")). "
          + "Name one with --topic <topic>, or add --keep-topics.")
    case .testFailed(let result):
      return result.failure ?? CLIFailure.runtime("invalid-response", "The test failed.")
    case .unreadable(let error), .tokenNotRemoved(let error): return error
    case .notSaved(let error, let restore):
      if let restore {
        out.note("Could not restore the previous token in the Keychain: \(restore.cliMessage)")
      }
      return error
    }
  }

  /// Whether a token would be sent along, wherever it comes from.
  func hasToken() async throws(NtfyError) -> Bool {
    let stored = try await environment.config.loadChecked()
    let keychain = try await environment.secrets.token()
    return [keychain, stored.token, environment.variables["NTFY_TOKEN"]]
      .contains { $0?.isEmpty == false }
  }

  /// The token a new one replaces. Not being able to read it (no Keychain dialog in a pipe) is
  /// not the same as none stored: then there is nothing to restore, and nothing to delete.
  private enum PreviousToken {
    case stored(String?)
    case unreadable(NtfyError)
  }

  private func previousToken() async -> PreviousToken {
    do throws(NtfyError) {
      return .stored(try await environment.secrets.token())
    } catch {
      return .unreadable(error)
    }
  }

  private func restore(_ previous: PreviousToken) async {
    do throws(NtfyError) {
      switch previous {
      case .stored(let token?): try await environment.secrets.setToken(token)
      case .stored(nil): try await environment.secrets.deleteToken()
      case .unreadable(let error):
        out.note(
          "The Keychain keeps the new token: the previous one could not be read "
            + "(\(error.cliMessage)).")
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
  var keepTopics = false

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
        guard let asked = try await askTopics(for: url) else { continue }
        topics = asked
      }
      do {
        if let token, !token.isEmpty {
          return try await setup.connect(url: url, token: token, keepTopics: keepTopics)
        }
        return try await setup.connectPublic(
          url: url, topics: topics, forgetToken: false, keepTopics: keepTopics)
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

  /// The topics to read without an account; the ones already typed for this server are the
  /// default. Nil after saying why the answer cannot be used.
  private func askTopics(for url: URL) async throws(NtfyError) -> [String]? {
    let config = try await setup.environment.config.loadChecked()
    let left = keepTopics ? [] : config.topicsLeftBehind(by: url)
    let typed = config.extraTopics.filter { !left.contains($0) }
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
