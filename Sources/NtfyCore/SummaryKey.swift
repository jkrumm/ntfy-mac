import Foundation

/// The summary endpoint's API key as its secret store holds it: the key and, on a second line, the
/// endpoint it was saved for. Only that endpoint's origin (`ServerOrigin.parts`) gets it.
public struct SummaryKey: Sendable, Equatable {
  public let key: String
  /// Nil for a key saved before there was an endpoint: the first one takes it.
  public let endpoint: String?

  public init(key: String, endpoint: String?) {
    self.key = key
    self.endpoint = endpoint
  }

  init?(stored: String?) {
    guard let stored, !stored.isEmpty else { return nil }
    let lines = stored.split(separator: "\n", maxSplits: 1).map(String.init)
    guard let key = lines.first else { return nil }
    self.init(key: key, endpoint: lines.count > 1 ? lines[1] : nil)
  }

  var stored: String { endpoint.map { "\(key)\n\($0)" } ?? key }

  /// Whether the key may go to `target`. With no target there is nowhere else for it to go.
  public func belongs(to target: String?) -> Bool {
    guard let endpoint, let target else { return true }
    return Self.sameOrigin(endpoint, target)
  }

  static func sameOrigin(_ one: String, _ other: String) -> Bool {
    guard let one = URL(string: one), let other = URL(string: other) else { return false }
    return ServerOrigin.parts(of: one) == ServerOrigin.parts(of: other)
  }
}

extension SecretStore {
  public func summaryKey() async throws(NtfyError) -> SummaryKey? {
    SummaryKey(stored: try await token())
  }

  public func setSummaryKey(_ key: String, for endpoint: String?) async throws(NtfyError) {
    try await setToken(SummaryKey(key: key, endpoint: endpoint).stored)
  }

  /// Before the provider changes: a key that names no endpoint yet stays with the old provider.
  /// `custom` without an address has none to name, so its key is set aside under a reserved
  /// address that no provider reaches.
  public func keepSummaryKey(from old: SummarySettings, to new: SummarySettings)
    async throws(NtfyError)
  {
    let unnamed = old.provider == new.provider ? nil : "https://custom.invalid"
    try await keepSummaryKey(at: old.keyHome ?? unnamed, movingTo: new.endpoint)
  }

  /// Before the configured endpoint changes from `old` to `new`: a key that names no endpoint
  /// yet was meant for `old`, so it stays there. A failure must stop the change.
  public func keepSummaryKey(at old: String?, movingTo new: String?) async throws(NtfyError) {
    guard let old, new.map({ !SummaryKey.sameOrigin(old, $0) }) ?? true,
      let saved = try await summaryKey(), saved.endpoint == nil
    else { return }
    try await setSummaryKey(saved.key, for: old)
  }
}
