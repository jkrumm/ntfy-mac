import NtfyCore
import Testing

/// A Keychain item the app saved, as the CLI meets it: a plain read opens a dialog nobody answers,
/// a read without asking is refused.
struct AskingSecretStore: SecretStore {
  func token() async throws(NtfyError) -> String? {
    Issue.record("read that would wait on the Keychain dialog")
    throw .permissionDenied
  }

  func tokenWithoutAsking() async throws(NtfyError) -> String? { throw .permissionDenied }
  func setToken(_ token: String) async throws(NtfyError) { throw .permissionDenied }
  func deleteToken() async throws(NtfyError) -> Bool { throw .permissionDenied }
}
