import NtfyCore

/// A store for a run in which nobody may be there to answer the Keychain's dialog: every read
/// fails instead of asking.
struct UnattendedSecretStore: SecretStore {
  let base: any SecretStore

  var isRunOnly: Bool { base.isRunOnly }

  func token() async throws(NtfyError) -> String? { try await base.tokenWithoutAsking() }
  func tokenWithoutAsking() async throws(NtfyError) -> String? { try await token() }
  func setToken(_ token: String) async throws(NtfyError) { try await base.setToken(token) }
  @discardableResult
  func deleteToken() async throws(NtfyError) -> Bool { try await base.deleteToken() }
}

extension CLIEnvironment {
  /// This environment with both secrets read that way.
  func unattended() -> CLIEnvironment {
    var environment = self
    environment.secrets = UnattendedSecretStore(base: secrets)
    // The override stays outermost: `storedSummaryKeys` looks for it there.
    if let keys = summaryKeys as? EnvironmentSecretStore {
      environment.summaryKeys = EnvironmentSecretStore(
        override: keys.override, base: UnattendedSecretStore(base: keys.base))
    } else {
      environment.summaryKeys = UnattendedSecretStore(base: summaryKeys)
    }
    return environment
  }
}
