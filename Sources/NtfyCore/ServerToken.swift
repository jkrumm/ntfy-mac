import Foundation

/// The access token as its secret store holds it: the token and, on a second line, the server
/// address it was saved for. Only that server (`ServerOrigin.covers`) gets it.
public struct ServerToken: Sendable, Equatable {
  public let token: String
  /// Nil for a token saved before tokens named their server: the first address takes it.
  public let address: String?

  public init(token: String, address: String? = nil) {
    self.token = token
    self.address = address
  }

  init?(stored: String?) {
    guard let stored, !stored.isEmpty else { return nil }
    let lines = stored.split(separator: "\n", maxSplits: 1).map(String.init)
    guard let token = lines.first else { return nil }
    self.init(token: token, address: lines.count > 1 ? lines[1] : nil)
  }

  var stored: String { address.map { "\(token)\n\($0)" } ?? token }

  /// Whether the token may go to `target`. With no target there is nowhere for it to go.
  public func belongs(to target: String?) -> Bool {
    guard let address, let target else { return true }
    guard let saved = Self.url(address), let wanted = Self.url(target) else { return false }
    return ServerOrigin.covers(saved, wanted)
  }

  /// An http or https address with a host; nil for anything else.
  static func url(_ raw: String) -> URL? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()),
      url.host()?.isEmpty == false
    else { return nil }
    return url
  }
}

extension SecretStore {
  public func serverToken() async throws(NtfyError) -> ServerToken? {
    ServerToken(stored: try await token())
  }

  /// `serverToken()` that fails instead of waiting on a dialog.
  public func serverTokenWithoutAsking() async throws(NtfyError) -> ServerToken? {
    ServerToken(stored: try await tokenWithoutAsking())
  }

  /// The saved token, for a caller about to use it with `address`. One that names no server yet
  /// (an install from before) is saved for `address` first, so it cannot follow a later change.
  public func serverToken(adopting address: String?) async throws(NtfyError) -> ServerToken? {
    guard let saved = try await serverToken(), saved.address == nil, !isRunOnly,
      let address, ServerToken.url(address) != nil
    else { return try await serverToken() }
    try await setToken(saved.token, for: address)
    return ServerToken(token: saved.token, address: address)
  }

  public func setToken(_ token: String, for address: String?) async throws(NtfyError) {
    try await setToken(ServerToken(token: token, address: address).stored)
  }
}
