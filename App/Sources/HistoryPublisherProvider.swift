import Foundation
import NtfyAppLogic
import NtfyClient
import NtfyCore
import NtfyPlatform

/// The composer's publisher: the settings `ntfy-mac publish` resolves (config file, Keychain,
/// environment), read on every send so a changed server or token applies at once.
struct ConfiguredPublisherProvider: PublisherProviding {
  let config: any ConfigStore
  let secrets: any SecretStore

  static func live() -> ConfiguredPublisherProvider {
    ConfiguredPublisherProvider(config: FileConfigStore(), secrets: KeychainSecretStore())
  }

  func resolve() async throws(NtfyError) -> PublisherResolution {
    let stored = try await config.loadChecked()
    let environment = ConfigEnvironment(ProcessInfo.processInfo.environment)
    let token = try await secrets.serverToken(
      adopting: ConfigResolver.address(config: stored, environment: environment))
    do {
      switch try ConfigResolver.resolve(
        config: stored, keychainToken: token,
        environment: environment)
      {
      case .configured(let settings):
        return .ready(
          NtfyPublisher(
            base: settings.url, token: settings.token, allowInsecure: settings.allowInsecure))
      case .notConfigured:
        return .notConfigured
      case .tokenNeeded(let url):
        return .invalid(
          "The saved token is for another server. Enter the token for "
            + "\(ServerOrigin.key(for: url)) in Settings.")
      }
    } catch {
      return .invalid(error.description)
    }
  }
}
