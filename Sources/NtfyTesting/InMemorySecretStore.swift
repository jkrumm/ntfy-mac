import NtfyCore

public actor InMemorySecretStore: SecretStore {
  private var stored: String?

  public init(token: String? = nil) {
    stored = token
  }

  public func token() -> String? { stored }
  public func setToken(_ token: String) { stored = token }
  @discardableResult
  public func deleteToken() -> Bool {
    defer { stored = nil }
    return stored != nil
  }
}
