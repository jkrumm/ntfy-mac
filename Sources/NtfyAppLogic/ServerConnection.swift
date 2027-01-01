import Foundation
import NtfyCore

/// Where a connection test stands, for the Server section and the onboarding step.
public enum ServerTestState: Sendable, Hashable {
  case idle
  case testing
  /// The test ended. `.ok` means the URL and token are saved.
  case finished(ServerTestResult)
  /// The URL and token are saved; the previous server's topics were not carried over.
  case savedWithout(topics: [String], dropped: [String])
  /// The server, without an account, is saved.
  case savedPublic(topics: [String], dropped: [String] = [])

  public var isSaved: Bool {
    switch self {
    case .finished(.ok), .savedWithout, .savedPublic: true
    case .idle, .testing, .finished: false
    }
  }

  public var isTesting: Bool { self == .testing }

  /// Which topics a move to another server left behind, and what to do; nil when none.
  public var droppedTopicsNote: String? {
    switch self {
    case .savedWithout(_, let dropped), .savedPublic(_, let dropped):
      guard !dropped.isEmpty else { return nil }
      return "Not carried over from the previous server: \(dropped.joined(separator: ", ")). "
        + "Add a topic again only if this server may see its name."
    case .idle, .testing, .finished: return nil
    }
  }
}

extension ServerTestResult {
  /// What happened and what to do about it, in one or two sentences.
  public var explanation: String {
    switch self {
    case .ok(let topics):
      switch topics.count {
      case 0: "Connected and saved. The account has no subscribed topics yet."
      case 1: "Connected and saved. Found 1 topic: \(topics[0])."
      default:
        "Connected and saved. Found \(topics.count) topics: \(topics.joined(separator: ", "))."
      }
    case .unauthorized:
      "The server rejected the access token. "
        + "Create a new one in the ntfy web app under Account, Access Tokens."
    case .needsSignIn(let topic): "\(topic): This topic needs a sign-in."
    case .rateLimited: "The server is limiting requests; try again in a minute."
    case .unreachable:
      "Could not reach the server. Check the address, your network or VPN, and try again."
    case .insecure:
      "The token would travel over plain http. Use an https address, or turn on "
        + "\u{201C}Allow the token over plain http\u{201D} in Settings for a server you trust."
    case .redirected:
      "The server redirected the request. The token is never sent to another address, "
        + "so enter the final address, usually the https one."
    case .invalid(let reason): reason
    }
  }
}

/// How the app reaches its server.
public enum ServerSignIn: Sendable, Hashable, CaseIterable {
  case token
  /// Public topics, no account (`Config.anonymous`).
  case publicTopics
}

/// What saving a server without an account came to.
enum PublicSetupOutcome: Sendable, Hashable {
  /// A token is stored and would go to the new server. Nothing was sent or written.
  case needsTokenRemoval
  case finished(ServerTestResult)
  /// Saved and read; `dropped` are the previous server's topics.
  case saved(topics: [String], dropped: [String])
}

/// Test, then save: the one place the Settings window and the onboarding turn a typed URL and
/// token or topic into stored ones. The URL goes to the config, the token to the Keychain only,
/// and nothing is stored unless the test passed.
struct ServerConnection {
  let config: any ConfigStore
  let secrets: any SecretStore
  let tester: any ServerTesting
  var environment = ConfigEnvironment()

  /// Whether the token saved for `saved` may go to `typed`: same scheme, host (any case) and port,
  /// defaults filled in. A move from http to https on the same host with default ports also
  /// counts; https to http never does. No saved address counts as another server.
  static func isSameServer(_ typed: URL, saved: String?) -> Bool {
    guard let saved, let old = try? ServerAddress.parse(saved) else { return false }
    return ServerOrigin.covers(old, typed)
  }

  /// - Parameter tokenText: Empty keeps the token already in the Keychain, for the saved server
  ///   only.
  func testAndSave(urlText: String, tokenText: String) async -> ServerTestState {
    func refused(_ reason: String) -> ServerTestState { .finished(.invalid(reason: reason)) }
    let url: URL
    do {
      url = try ServerAddress.parse(urlText)
    } catch {
      return refused(error.description)
    }
    let typed = tokenText.trimmingCharacters(in: .whitespacesAndNewlines)
    let saved = typed.isEmpty ? await savedToken() : nil
    let token = typed.isEmpty ? (saved?.token ?? "") : typed
    guard !token.isEmpty else { return refused("Enter the access token.") }
    // Before any request: the saved token belongs to the server it was saved for.
    if typed.isEmpty {
      let savedURL = (try? await config.load())?.url
      guard Self.isSameServer(url, saved: savedURL), saved?.belongs(to: url.absoluteString) == true
      else { return refused("This is another server. Enter its access token.") }
    }
    let allowInsecure = (try? await config.load().allowInsecure) ?? false
    let result = await tester.test(
      url: url.absoluteString, token: token, allowInsecure: allowInsecure)
    return await keep(result, of: url, token: typed.isEmpty ? nil : typed)
  }

  /// Saves the server of a passed test and says which topics of the previous one stayed behind.
  private func keep(_ result: ServerTestResult, of url: URL, token: String?) async
    -> ServerTestState
  {
    guard case .ok(let topics) = result else { return .finished(result) }
    let dropped = (try? await config.load())?.topicsLeftBehind(by: url) ?? []
    if let reason = await save(url, token: token) {
      return .finished(.invalid(reason: "The connection works, but saving failed: \(reason)"))
    }
    return dropped.isEmpty ? .finished(result) : .savedWithout(topics: topics, dropped: dropped)
  }

  /// Saves a tested server; nil when done, else why not. A new token goes to the Keychain first:
  /// the running app reloads on the file and reads the token then. When the file cannot be
  /// written, the Keychain gets its previous token back.
  private func save(_ url: URL, token: String?) async -> String? {
    let address = url.absoluteString
    var previous: String?
    if let token {
      do throws(NtfyError) {
        previous = try await secrets.token()
        try await secrets.setToken(token, for: address)
      } catch {
        return "\(error)."
      }
    }
    do throws(NtfyError) {
      try await config.update { stored in
        stored.move(to: url)
        stored.token = nil
        stored.anonymous = false
      }
    } catch {
      var reason = "\(error)."
      guard token != nil else { return reason }
      do throws(NtfyError) {
        if let previous {
          try await secrets.setToken(previous)
        } else {
          try await secrets.deleteToken()
        }
      } catch {
        reason += " The previous token could not be restored."
      }
      return reason
    }
    return nil
  }

  /// Saves a server that is read without an account (`PublicServerSetup`), in the window's words.
  ///
  /// - Parameter topicText: Added to the topics already in the config; empty keeps only those.
  func testAndSavePublic(urlText: String, topicText: String, removeToken: Bool) async
    -> PublicSetupOutcome
  {
    func refused(_ reason: String) -> PublicSetupOutcome { .finished(.invalid(reason: reason)) }
    let url: URL
    do {
      url = try ServerAddress.parse(urlText)
    } catch {
      return refused(error.description)
    }
    let topic = topicText.trimmingCharacters(in: .whitespacesAndNewlines)
    if !topic.isEmpty, !TopicResolver.isValid(topic) {
      return refused("\(topic) is not a topic name: letters, digits, - and _, at most 64.")
    }
    let setup = PublicServerSetup(config: config, secrets: secrets, tester: tester)
    do throws(PublicServerSetup.Refusal) {
      let connected = try await setup.connect(
        url: url, adding: topic.isEmpty ? [] : [topic], removeToken: removeToken,
        environmentToken: environment.token)
      return .saved(topics: connected.topics, dropped: connected.dropped)
    } catch {
      switch error {
      case .tokenStored: return .needsTokenRemoval
      case .testFailed(let result): return .finished(result)
      case .environmentToken:
        return refused("NTFY_TOKEN is set and would be sent to the server. Unset it first.")
      case .unreadable(let cause):
        return refused("The saved settings could not be read: \(cause).")
      case .noTopic(let dropped): return refused(Self.noTopicReason(dropped: dropped))
      case .tokenNotRemoved(let cause):
        return refused("The token could not be removed, so nothing was saved: \(cause).")
      case .notSaved(let cause, let restore):
        let lost =
          restore == nil ? "" : " The removed token could not be put back; enter it again."
        return refused("The connection works, but saving failed: \(cause).\(lost)")
      }
    }
  }

  private static func noTopicReason(dropped: [String]) -> String {
    guard !dropped.isEmpty else { return "Enter a topic to read." }
    return "Topics of the previous server are not carried over: "
      + "\(dropped.joined(separator: ", ")). Enter a topic to read."
  }

  /// The stored token, bound to the saved address if it named none yet. Nil when there is none or
  /// the Keychain cannot be read or written.
  private func savedToken() async -> ServerToken? {
    let address = (try? await config.load())?.url
    return try? await secrets.serverToken(adopting: address)
  }
}
