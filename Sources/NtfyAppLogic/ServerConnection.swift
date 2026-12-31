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

  /// Saves a server that is read without an account. A token always wins over that choice and
  /// would go to the typed server, so a stored one stays unless `removeToken` says otherwise; it
  /// is deleted only after the test passed and comes back when the config cannot be written.
  ///
  /// - Parameter topicText: Added to the topics already in the config; empty keeps only those.
  func testAndSavePublic(urlText: String, topicText: String, removeToken: Bool) async
    -> PublicSetupOutcome
  {
    let plan: PublicPlan
    do throws(Refusal) {
      plan = try await publicPlan(urlText: urlText, topicText: topicText)
    } catch {
      return .finished(.invalid(reason: error.reason))
    }
    guard !plan.holdsToken || removeToken else { return .needsTokenRemoval }
    let result = await tester.testPublic(url: plan.address, topics: plan.topics)
    guard case .ok = result else { return .finished(result) }
    do throws(Refusal) {
      try await savePublic(plan)
    } catch {
      return .finished(.invalid(reason: error.reason))
    }
    return .finished(result)
  }

  /// What a public save would do, from what was typed and what is stored now.
  private struct PublicPlan {
    let address: String
    /// Everything to test, the saved topics first.
    let topics: [String]
    let added: [String]
    /// A token from the Keychain or the file.
    let holdsToken: Bool
    let keychainToken: String?
  }

  private struct Refusal: Error {
    let reason: String
  }

  private func publicPlan(urlText: String, topicText: String) async throws(Refusal) -> PublicPlan {
    guard environment.token?.isEmpty != false else {
      throw Refusal(reason: "NTFY_TOKEN is set and would be sent to the server. Unset it first.")
    }
    let url: URL
    do {
      url = try ServerAddress.parse(urlText)
    } catch {
      throw Refusal(reason: error.description)
    }
    let topic = topicText.trimmingCharacters(in: .whitespacesAndNewlines)
    if !topic.isEmpty, !TopicResolver.isValid(topic) {
      throw Refusal(reason: "\(topic) is not a topic name: letters, digits, - and _, at most 64.")
    }
    let stored: Config
    let keychain: String?
    do throws(NtfyError) {
      stored = try await config.load()
      keychain = try await secrets.token()
    } catch {
      throw Refusal(reason: "The saved settings could not be read: \(error).")
    }
    let added = topic.isEmpty || stored.extraTopics.contains(topic) ? [] : [topic]
    let topics = stored.extraTopics + added
    guard !topics.isEmpty else { throw Refusal(reason: "Enter a topic to read.") }
    let held = ConfigResolver.token(
      config: stored, keychainToken: keychain, environment: ConfigEnvironment())
    return PublicPlan(
      address: url.absoluteString, topics: topics, added: added, holdsToken: held != nil,
      keychainToken: keychain)
  }

  private func savePublic(_ plan: PublicPlan) async throws(Refusal) {
    if plan.keychainToken != nil {
      do throws(NtfyError) {
        try await secrets.deleteToken()
      } catch {
        throw Refusal(reason: "The token could not be removed, so nothing was saved: \(error).")
      }
    }
    let (address, added) = (plan.address, plan.added)
    do throws(NtfyError) {
      try await config.update { stored in
        stored.url = address
        stored.token = nil
        stored.anonymous = true
        stored.extraTopics += added.filter { !stored.extraTopics.contains($0) }
      }
    } catch {
      var reason = "The connection works, but saving failed: \(error)."
      if let token = plan.keychainToken {
        do throws(NtfyError) {
          try await secrets.setToken(token)
        } catch {
          reason += " The removed token could not be put back; enter it again."
        }
      }
      throw Refusal(reason: reason)
    }
  }

  private func effectiveToken(_ typed: String) async -> String? {
    if !typed.isEmpty { return typed }
    guard let stored = try? await secrets.token(), !stored.isEmpty else { return nil }
    return stored
  }
}
