import Foundation
import NtfyCore
import Observation

/// Where the welcome's own message stands.
public enum WelcomeArrival: Sendable, Hashable {
  case idle
  case sending
  /// The server took it; it is not in the history yet.
  case waiting
  case arrived
  /// Twenty seconds without it.
  case nothingYet
  /// The server does not let this topic be written.
  case refused
  case failed(String)
}

/// The welcome window: two steps, one window. Connect (with a token or a public topic), then see a
/// real message arrive, with the notification permission and the login item beside it.
///
/// Closing the window dismisses the onboarding for good; that lives in the app's
/// `OnboardingState`, so the model does not know about it.
@MainActor @Observable
public final class OnboardingModel {
  public enum Step: Int, Sendable, CaseIterable {
    case connect, see

    public var title: String {
      switch self {
      case .connect: "Connect"
      case .see: "See a message arrive"
      }
    }
  }

  public struct Dependencies {
    public var config: any ConfigStore
    public var secrets: any SecretStore
    public var tester: any ServerTesting
    public var loginItem: any LoginItemControlling
    public var source: any PipelineSource
    public var publisher: any PublisherProviding
    public var clock: any NtfyCore.Clock
    /// For `NTFY_TOKEN`, which rules out reading without an account.
    public var environment: ConfigEnvironment

    public init(
      config: any ConfigStore, secrets: any SecretStore, tester: any ServerTesting,
      loginItem: any LoginItemControlling, source: any PipelineSource,
      publisher: any PublisherProviding, clock: any NtfyCore.Clock,
      environment: ConfigEnvironment = ConfigEnvironment()
    ) {
      self.config = config
      self.secrets = secrets
      self.tester = tester
      self.loginItem = loginItem
      self.source = source
      self.publisher = publisher
      self.clock = clock
      self.environment = environment
    }
  }

  public static let testMessage = "Hello from this Mac"
  static let patience: Duration = .seconds(20)

  public private(set) var step = Step.connect
  public private(set) var serverTest = ServerTestState.idle
  /// Why the login item could not be changed.
  public private(set) var loginError: String?

  public var signIn = ServerSignIn.token {
    didSet { if signIn != oldValue, !serverTest.isTesting { serverTest = .idle } }
  }
  public var urlText = ""
  /// Typed only; the model never fills it from the Keychain.
  public var tokenText = ""
  public var publicURLText = SettingsModel.publicServer
  public var publicTopicText = ""
  /// A public save waits for the yes to removing the stored token.
  public var confirmsTokenRemoval = false
  /// Applied by `finish()`, never before.
  public var launchAtLogin = false
  /// Set by the app for the welcome it opens on its own, which offers the login item ticked.
  @ObservationIgnored public var isFirstWelcome = false

  /// The topics the saved server is read for.
  public internal(set) var topics: [String] = []
  public var selectedTopic: String? {
    didSet { if selectedTopic != oldValue { forgetSent() } }
  }
  public var newTopicText = ""
  public internal(set) var topicError: String?
  public internal(set) var connection = ConnectionSummary.connecting
  public internal(set) var arrival = WelcomeArrival.idle

  var server: URL?
  var isPublic = false

  public let permission: NotificationPermissionFlow

  @ObservationIgnored let dependencies: Dependencies
  @ObservationIgnored private let connector: ServerConnection
  @ObservationIgnored var handles: PipelineHandles?
  @ObservationIgnored var following: Task<Void, Never>?
  @ObservationIgnored var pipelineTasks: [Task<Void, Never>] = []
  @ObservationIgnored var sent: PublishedMessage?
  @ObservationIgnored var patienceTask: Task<Void, Never>?
  /// Counts clicks, so an answer to an earlier one changes nothing.
  @ObservationIgnored var attempt = 0

  public init(_ dependencies: Dependencies, permission: NotificationPermissionFlow) {
    self.dependencies = dependencies
    connector = ServerConnection(
      config: dependencies.config, secrets: dependencies.secrets, tester: dependencies.tester,
      environment: dependencies.environment)
    self.permission = permission
  }

  /// Back to a clean first step, for the window opening again ("Set up again").
  public func reset() {
    step = .connect
    serverTest = .idle
    loginError = nil
    signIn = .token
    urlText = ""
    tokenText = ""
    publicURLText = SettingsModel.publicServer
    publicTopicText = ""
    confirmsTokenRemoval = false
    topics = []
    selectedTopic = nil
    newTopicText = ""
    topicError = nil
    forgetSent()
    launchAtLogin = isFirstWelcome || dependencies.loginItem.state().isEnabled
  }

  // MARK: Connect

  public var canConnect: Bool {
    guard !serverTest.isTesting else { return false }
    switch signIn {
    case .token: return !Self.isBlank(urlText) && !Self.isBlank(tokenText)
    case .publicTopics: return !Self.isBlank(publicURLText)
    }
  }

  /// Tests what was typed; saves it and moves on when the server accepts it.
  public func connect() async {
    guard canConnect else { return }
    switch signIn {
    case .token: await connectWithToken()
    case .publicTopics: await connectPublic(removeToken: false)
    }
  }

  /// The yes to "This removes your token."
  public func confirmTokenRemoval() async {
    guard !serverTest.isTesting else { return }
    await connectPublic(removeToken: true)
  }

  private func connectWithToken() async {
    serverTest = .testing
    let state = await connector.testAndSave(urlText: urlText, tokenText: tokenText)
    serverTest = state
    let found: [String]
    switch state {
    case .finished(.ok(let topics)), .savedWithout(let topics, _): found = topics
    default: return
    }
    tokenText = ""
    await showTopics(found)
  }

  private func connectPublic(removeToken: Bool) async {
    serverTest = .testing
    let outcome = await connector.testAndSavePublic(
      urlText: publicURLText, topicText: publicTopicText, removeToken: removeToken)
    switch outcome {
    case .needsTokenRemoval:
      serverTest = .idle
      confirmsTokenRemoval = true
    case .finished(let result):
      serverTest = .finished(result)
    case .saved(let readable, let dropped):
      serverTest = .savedPublic(topics: readable, dropped: dropped)
      tokenText = ""
      await showTopics(readable)
    }
  }

  private func showTopics(_ found: [String]) async {
    do throws(NtfyError) {
      let stored = try await dependencies.config.load()
      topics = found + stored.extraTopics.filter { !found.contains($0) }
      isPublic = stored.anonymous
      server = stored.url.flatMap { try? ServerAddress.parse($0) }
    } catch {
      topics = found
      topicError = "The saved settings could not be read: \(error)."
    }
    selectedTopic = topics.first
    step = .see
  }

  // MARK: Finish

  /// Applies the login-item choice. `false` when macOS refused it (see `loginError`); the window
  /// should stay open then.
  public func finish() async -> Bool {
    loginError = nil
    let loginItems = dependencies.loginItem
    let current = loginItems.state()
    let matches =
      launchAtLogin ? current == .enabled : [.notRegistered, .notFound].contains(current)
    guard !matches else { return true }
    do throws(NtfyError) {
      _ = try loginItems.setEnabled(launchAtLogin)
      return true
    } catch {
      loginError = "The login item could not be turned \(launchAtLogin ? "on" : "off"): \(error)"
      return false
    }
  }

  /// Re-reads the notification permission; call it when the app becomes active again.
  public func refreshPermission() async {
    await permission.refresh()
  }

  private static func isBlank(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespaces).isEmpty
  }
}
