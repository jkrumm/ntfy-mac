import Foundation

/// What the app root does after the settings were resolved again.
public enum PipelineReload: Sendable, Hashable {
  /// The running pipeline (or the idle state) stays as it is.
  case keep
  /// Tear down what runs, then build a new pipeline from the settings.
  case rebuild
  /// Tear down what runs; nothing is configured.
  case idle

  /// Decides from the settings the pipeline was built with and what resolving them now gave.
  /// Only what the connection depends on forces a rebuild; sounds, dismiss times and the
  /// re-alert options are read per notification and never do. A failed resolution (a half-written
  /// file, an unreadable Keychain) never tears anything down: only a positively empty
  /// configuration does.
  public static func decide(current: Settings?, outcome: SettingsOutcome) -> PipelineReload {
    switch (current, outcome) {
    case (_, .failed): .keep
    case (nil, .unconfigured): .keep
    case (nil, .resolved): .rebuild
    case (.some, .unconfigured): .idle
    case (nil, .tokenNeeded): .keep
    case (.some, .tokenNeeded): .idle
    case (let old?, .resolved(let new)): old.connection == new.connection ? .keep : .rebuild
    }
  }
}

/// What resolving the settings came to.
public enum SettingsOutcome: Sendable, Hashable {
  case resolved(Settings)
  /// Positively nothing configured: no URL, or neither a token nor `Config.anonymous`.
  case unconfigured
  /// The saved token is for another server than the configured one (its origin here), so there is
  /// nothing to connect with.
  case tokenNeeded(server: String)
  /// Something could not be read or is invalid; the reason is for the log.
  case failed(String)
}

extension SettingsOutcome {
  /// Reads the settings the app connects with. Anything that cannot be read or validated is
  /// `.failed`, never `.unconfigured`: a half-written file or a Keychain hiccup must not stop a
  /// healthy stream.
  public static func read(
    config store: any ConfigStore, secrets: any SecretStore, environment: ConfigEnvironment
  ) async -> SettingsOutcome {
    let config: Config
    do throws(NtfyError) {
      config = try await store.loadChecked()
    } catch {
      return .failed("config file: \(error)")
    }
    let token: ServerToken?
    do throws(NtfyError) {
      token = try await secrets.serverToken(
        adopting: ConfigResolver.address(config: config, environment: environment))
    } catch {
      return .failed("keychain: \(error)")
    }
    do {
      switch try ConfigResolver.resolve(
        config: config, keychainToken: token, environment: environment)
      {
      case .configured(let settings): return .resolved(settings)
      case .notConfigured: return .unconfigured
      case .tokenNeeded(let url): return .tokenNeeded(server: ServerOrigin.key(for: url))
      }
    } catch {
      return .failed(error.description)
    }
  }
}

/// The part of `Settings` a running pipeline is built from.
public struct SettingsConnection: Sendable, Hashable {
  public let url: URL
  public let token: String?
  public let topics: [String]?
  public let extraTopics: [String]
  public let allowInsecure: Bool
}

extension Settings {
  public var connection: SettingsConnection {
    SettingsConnection(
      url: url, token: token, topics: topics, extraTopics: extraTopics,
      allowInsecure: allowInsecure)
  }

  /// `scheme://host[:port]` in lower case, the key the history stores a server under.
  public var origin: String { ServerOrigin.key(for: url) }

  /// The topic selection for the stream supervisor.
  public var topicSelection: TopicSelection {
    TopicSelection(override: topics, extra: extraTopics)
  }
}

public enum ServerOrigin {
  /// The history key while no server is configured; no real origin has this shape.
  public static let local = "local"

  /// What makes two addresses the same origin: scheme and host in lower case, the default port
  /// filled in. Where a token may go is decided on this.
  public struct Parts: Sendable, Equatable {
    public let scheme: String?
    public let host: String?
    public let port: Int
  }

  /// Whether a token saved for `saved` may go to `target`: the same parts, or a move from http to
  /// https on the same host with default ports. https to http never counts.
  public static func covers(_ saved: URL, _ target: URL) -> Bool {
    let from = parts(of: saved)
    let wanted = parts(of: target)
    guard from.host != nil, from.host == wanted.host else { return false }
    if from.scheme == wanted.scheme { return from.port == wanted.port }
    return from.scheme == "http" && from.port == 80 && wanted.scheme == "https"
      && wanted.port == 443
  }

  public static func parts(of url: URL) -> Parts {
    let scheme = url.scheme?.lowercased()
    return Parts(
      scheme: scheme, host: url.host()?.lowercased(),
      port: url.port ?? (scheme == "https" ? 443 : 80))
  }

  /// `scheme://host[:port]` in lower case, the key the history stores a server under.
  public static func key(for url: URL) -> String {
    let scheme = url.scheme?.lowercased() ?? "https"
    let host = url.host()?.lowercased() ?? ""
    guard let port = url.port else { return "\(scheme)://\(host)" }
    return "\(scheme)://\(host):\(port)"
  }
}
