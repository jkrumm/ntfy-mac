import Foundation
import NtfyCore
import Security

/// Stores the access token as a generic password item in the login Keychain.
public struct KeychainSecretStore: SecretStore {
  let service: String
  let account: String

  public init(service: String = Log.subsystem, account: String = "token") {
    self.service = service
    self.account = account
  }

  /// The API key of the summary endpoint.
  public static var summaryKey: KeychainSecretStore { KeychainSecretStore(account: "summary-key") }

  private var identity: [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
  }

  public func token() async throws(NtfyError) -> String? {
    var query = identity
    query[kSecReturnData] = true
    query[kSecMatchLimit] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else { throw Self.error(status) }
    guard let token = String(data: data, encoding: .utf8) else {
      throw .storage("keychain item is not valid UTF-8")
    }
    return token
  }

  /// An item another binary saved (the app's, read by the CLI) makes `token()` wait on a dialog.
  /// Only the file-based keychain's own switch refuses instead: `kSecUseAuthenticationUIFail`
  /// waits too (checked in a macOS 26 guest). The switch holds for the whole process, so this
  /// is for the CLI, one read at a time.
  public func tokenWithoutAsking() async throws(NtfyError) -> String? {
    let dialogs: any KeychainDialogs.Type = LegacyKeychainDialogs.self
    let allowed = dialogs.allowed
    let status = dialogs.allow(false)
    // Still allowed to ask: reading now could wait for ever.
    guard status == errSecSuccess else { throw Self.error(status) }
    defer { _ = dialogs.allow(allowed) }
    return try await token()
  }

  public func setToken(_ token: String) async throws(NtfyError) {
    let data = Data(token.utf8)
    if try update(data) { return }
    var attributes = identity
    attributes[kSecValueData] = data
    let add = SecItemAdd(attributes as CFDictionary, nil)
    if add == errSecSuccess { return }
    // Lost a race with another writer between the update and the add: update once more.
    guard add == errSecDuplicateItem, try update(data) else { throw Self.error(add) }
  }

  /// Returns false when no item exists yet.
  private func update(_ data: Data) throws(NtfyError) -> Bool {
    let status = SecItemUpdate(identity as CFDictionary, [kSecValueData: data] as CFDictionary)
    if status == errSecSuccess { return true }
    if status == errSecItemNotFound { return false }
    throw Self.error(status)
  }

  @discardableResult
  public func deleteToken() async throws(NtfyError) -> Bool {
    let status = SecItemDelete(identity as CFDictionary)
    if status == errSecItemNotFound { return false }
    guard status == errSecSuccess else { throw Self.error(status) }
    return true
  }

  private static func error(_ status: OSStatus) -> NtfyError {
    status == errSecAuthFailed || status == errSecInteractionNotAllowed
      ? .permissionDenied : .storage("keychain status \(status)")
  }
}

/// The switch is deprecated with the rest of `SecKeychain` and has no successor for a file-based
/// item. Called through the protocol, so warnings-as-errors stays on.
private protocol KeychainDialogs {
  static var allowed: Bool { get }
  static func allow(_ allowed: Bool) -> OSStatus
}

private enum LegacyKeychainDialogs: KeychainDialogs {
  @available(macOS, deprecated: 10.10)
  static var allowed: Bool {
    var state: DarwinBoolean = true
    // Unreadable counts as allowed, the state every process starts in.
    return SecKeychainGetUserInteractionAllowed(&state) != errSecSuccess || state.boolValue
  }

  @available(macOS, deprecated: 10.10)
  static func allow(_ allowed: Bool) -> OSStatus {
    SecKeychainSetUserInteractionAllowed(allowed)
  }
}
