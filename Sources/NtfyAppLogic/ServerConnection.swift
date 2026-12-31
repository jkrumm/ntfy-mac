import Foundation
import NtfyCore

/// Where a connection test stands, for the Server section and the onboarding step.
public enum ServerTestState: Sendable, Hashable {
  case idle
  case testing
  /// The test ended. `.ok` means the URL and token are saved.
  case finished(ServerTestResult)
  /// The server, without an account, is saved.
  case savedPublic(topics: [String])

  public var isSaved: Bool {
    switch self {
    case .finished(.ok), .savedPublic: true
    case .idle, .testing, .finished: false
    }
  }

  public var isTesting: Bool { self == .testing }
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
    let from = ServerOrigin.parts(of: old)
    let target = ServerOrigin.parts(of: typed)
    guard from.host != nil, from.host == target.host else { return false }
    if from.scheme == target.scheme { return from.port == target.port }
    return from.scheme == "http" && from.port == 80
      && target.scheme == "https" && target.port == 443
  }

  /// - Parameter tokenText: Empty keeps the token already in the Keychain, for the saved server
  ///   only.
  func testAndSave(urlText: String, tokenText: String) async -> ServerTestResult {
    let url: URL
    do {
      url = try ServerAddress.parse(urlText)
    } catch {
      return .invalid(reason: error.description)
    }
    let typed = tokenText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let token = await effectiveToken(typed) else {
      return .invalid(reason: "Enter the access token.")
    }
    // Before any request: the saved token belongs to the saved server.
    if typed.isEmpty, !Self.isSameServer(url, saved: (try? await config.load())?.url) {
      return .invalid(reason: "This is another server. Enter its access token.")
    }
    let allowInsecure = (try? await config.load().allowInsecure) ?? false
    let result = await tester.test(
      url: url.absoluteString, token: token, allowInsecure: allowInsecure)
    guard case .ok = result else { return result }
    let address = url.absoluteString
    let previous = try? await config.load()
    do throws(NtfyError) {
      try await config.update { stored in
        stored.url = address
        stored.token = nil
        stored.anonymous = false
      }
    } catch {
      return .invalid(reason: "The connection works, but saving failed: \(error).")
    }
    guard !typed.isEmpty else { return result }
    do throws(NtfyError) {
      try await secrets.setToken(typed)
    } catch {
      // The URL is already stored; put the old address back so it keeps matching the old token.
      // Without a readable previous config there is nothing safe to put back.
      var reason = "The connection works, but saving failed: \(error)."
      if let previous {
        let (oldURL, oldToken) = (previous.url, previous.token)
        let wasAnonymous = previous.anonymous
        do throws(NtfyError) {
          try await config.update { stored in
            stored.url = oldURL
            stored.token = oldToken
            stored.anonymous = wasAnonymous
          }
        } catch {
          reason += " The previous settings could not be restored."
        }
      }
      return .invalid(reason: reason)
    }
    return result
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
      let topics = try await setup.connect(
        url: url, adding: topic.isEmpty ? [] : [topic], removeToken: removeToken,
        environmentToken: environment.token)
      return .finished(.ok(topics: topics))
    } catch {
      switch error {
      case .tokenStored: return .needsTokenRemoval
      case .testFailed(let result): return .finished(result)
      case .environmentToken:
        return refused("NTFY_TOKEN is set and would be sent to the server. Unset it first.")
      case .unreadable(let cause):
        return refused("The saved settings could not be read: \(cause).")
      case .noTopic: return refused("Enter a topic to read.")
      case .tokenNotRemoved(let cause):
        return refused("The token could not be removed, so nothing was saved: \(cause).")
      case .notSaved(let cause, let restore):
        let lost =
          restore == nil ? "" : " The removed token could not be put back; enter it again."
        return refused("The connection works, but saving failed: \(cause).\(lost)")
      }
    }
  }

  private func effectiveToken(_ typed: String) async -> String? {
    if !typed.isEmpty { return typed }
    guard let stored = try? await secrets.token(), !stored.isEmpty else { return nil }
    return stored
  }
}
