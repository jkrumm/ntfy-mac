import Foundation

/// Saves a server that is read without an account, for `setup --anonymous` and the Settings
/// window. A token always wins over that choice and would go to the new server, so a stored one
/// stays unless `removeToken` says otherwise; it is deleted only after the test passed and comes
/// back when the config cannot be written.
public struct PublicServerSetup: Sendable {
  public enum Refusal: Error, Sendable, Hashable {
    /// `NTFY_TOKEN` is set; it cannot be removed from here.
    case environmentToken
    /// The config or the Keychain could not be read.
    case unreadable(NtfyError)
    /// `dropped`: topics of the previous server that were not carried over.
    case noTopic(dropped: [String])
    /// A token is in the Keychain or the file. Nothing was sent or written.
    case tokenStored
    case testFailed(ServerTestResult)
    /// The Keychain kept the token, so nothing was saved.
    case tokenNotRemoved(NtfyError)
    /// The config was not written. `restore` says why the removed token could not be put back.
    case notSaved(NtfyError, restore: NtfyError?)
  }

  public struct Connected: Sendable, Hashable {
    /// The topics that were read.
    public let topics: [String]
    /// Topics of the previous server that were not carried over.
    public let dropped: [String]
  }

  private let config: any ConfigStore
  private let secrets: any SecretStore
  private let tester: any ServerTesting

  public init(config: any ConfigStore, secrets: any SecretStore, tester: any ServerTesting) {
    self.config = config
    self.secrets = secrets
    self.tester = tester
  }

  /// - Parameters:
  ///   - added: Topics to add to the ones in the config; all of them are tested.
  ///   - keepTopics: Keep the config's topics even when `url` is another server; without it they
  ///     are neither asked for there nor saved (`Config.topicsLeftBehind`).
  ///   - willTest: Called once, before the first request.
  public func connect(
    url: URL, adding added: [String], removeToken: Bool, environmentToken: String?,
    keepTopics: Bool = false, willTest: @Sendable () -> Void = {}
  ) async throws(Refusal) -> Connected {
    guard environmentToken?.isEmpty != false else { throw .environmentToken }
    let stored: Config
    let previous: String?
    do throws(NtfyError) {
      stored = try await config.loadChecked()
      previous = try await secrets.token()
    } catch {
      throw .unreadable(error)
    }
    let left = keepTopics ? [] : stored.topicsLeftBehind(by: url)
    let dropped = left.filter { !added.contains($0) }
    let wanted = Self.adding(added, to: stored.extraTopics.filter { !left.contains($0) })
    guard !wanted.isEmpty else { throw .noTopic(dropped: dropped) }
    // Any stored token counts, whichever server it was saved for.
    let held = [previous, stored.token].contains { $0?.isEmpty == false }
    guard !held || removeToken else { throw .tokenStored }
    willTest()
    let result = await tester.testPublic(url: url.absoluteString, topics: wanted)
    guard case .ok(let readable) = result else { throw .testFailed(result) }
    try await save(url: url, adding: added, keepTopics: keepTopics, replacing: previous)
    return Connected(topics: readable, dropped: dropped)
  }

  private func save(url: URL, adding added: [String], keepTopics: Bool, replacing token: String?)
    async throws(Refusal)
  {
    if token != nil {
      do throws(NtfyError) {
        try await secrets.deleteToken()
      } catch {
        throw .tokenNotRemoved(error)
      }
    }
    do throws(NtfyError) {
      try await config.update { stored in
        stored.move(to: url, keepingTopics: keepTopics)
        stored.token = nil
        stored.anonymous = true
        stored.extraTopics = Self.adding(added, to: stored.extraTopics)
      }
    } catch {
      var restore: NtfyError?
      if let token {
        do throws(NtfyError) {
          try await secrets.setToken(token)
        } catch let failure {
          restore = failure
        }
      }
      throw .notSaved(error, restore: restore)
    }
  }

  private static func adding(_ topics: [String], to existing: [String]) -> [String] {
    topics.reduce(into: existing) { if !$0.contains($1) { $0.append($1) } }
  }
}
