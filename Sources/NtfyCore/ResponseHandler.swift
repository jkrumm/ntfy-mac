import Foundation

/// What the user did with a notification, as the platform adapter reports it. The ids come from
/// outside the process and are never trusted: `ResponseHandler` looks everything up again.
public struct NotificationResponse: Sendable, Hashable {
  public enum Kind: Sendable, Hashable {
    /// The notification body was clicked.
    case body
    /// A button was pressed.
    case button(id: String)
  }

  public let ref: MessageRef
  public let kind: Kind

  public init(ref: MessageRef, kind: Kind) {
    self.ref = ref
    self.kind = kind
  }
}

/// How a response ended; the handler never throws.
public enum ResponseOutcome: Sendable, Hashable {
  case completed
  /// Nothing to do: the message or button is unknown.
  case ignored(String)
  /// The user said no to the confirmation.
  case declined
  /// The policy forbids the action now.
  case denied(String)
  case failed(NtfyError)
}

/// The part of `DeliveryService` that responses need.
public protocol ResponseDelivering: Sendable {
  func acknowledge(topic: String, id: String) async throws(NtfyError)
  /// Marks the message read and acknowledged.
  func opened(topic: String, id: String) async throws(NtfyError)
  /// Answers a question with one of its options; a late answer only clears the question.
  func answer(topic: String, id: String, option: String) async throws(NtfyError)
  /// A message that was shown although the history could not store it; nil for any other.
  func unstoredMessage(_ ref: MessageRef) async -> NtfyMessage?
}

extension DeliveryService: ResponseDelivering {}

/// Turns notification clicks and button presses into effects.
///
/// Everything is derived again from the history (or delivery's own record of what the history could
/// not store) and the current config, so a forged or stale id
/// is a logged no-op and a config change since posting is honoured.
public struct ResponseHandler: Sendable {
  let delivery: any ResponseDelivering
  let inbox: any HistoryInbox
  let config: any ConfigStore
  let opener: any LinkOpening
  let clipboard: any ClipboardWriting
  let presenter: any HistoryPresenting
  let confirmer: any ActionConfirming
  let runner: any HTTPActionRunning
  let server: URL?
  let hosts: (any HostResolving)?
  let log: @Sendable (String) -> Void

  /// - Parameters:
  ///   - server: the configured ntfy server, whose own origin a button may target after a yes.
  ///   - hosts: tells whether that server's name points into a private network; without it the
  ///     name counts as private.
  public init(
    delivery: any ResponseDelivering, inbox: any HistoryInbox, config: any ConfigStore,
    opener: any LinkOpening, clipboard: any ClipboardWriting,
    presenter: any HistoryPresenting, confirmer: any ActionConfirming,
    runner: any HTTPActionRunning, server: URL? = nil, hosts: (any HostResolving)? = nil,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.delivery = delivery
    self.inbox = inbox
    self.config = config
    self.opener = opener
    self.clipboard = clipboard
    self.presenter = presenter
    self.confirmer = confirmer
    self.runner = runner
    self.server = server
    self.hosts = hosts
    self.log = log
  }

  @discardableResult
  public func handle(_ response: NotificationResponse) async -> ResponseOutcome {
    let ref = response.ref
    let found: StoredMessage?
    do throws(NtfyError) {
      found = try await storedMessage(ref)
    } catch {
      return .failed(error)
    }
    guard let stored = found else { return ignored("unknown message \(ref.topic)/\(ref.id)") }
    let settings = await currentConfig()
    let content = DeliveryPolicy.content(for: stored.message, config: settings)
    switch response.kind {
    case .body:
      if stored.message.isQuestion { return await openQuestion(ref) }
      return await open(content)
    case .button(let id):
      guard let button = content.buttons.first(where: { $0.id == id }) else {
        return ignored("unknown button \(id) on \(ref.topic)/\(ref.id)")
      }
      return await press(button, of: stored.message)
    }
  }

  // MARK: Sender actions

  /// Runs the sender's action at `index` of a stored message: the one way a banner button and a
  /// button in History send a request, so both ask and refuse alike. The action is taken by its
  /// place, since two may carry the same label and URL.
  public func run(actionAt index: Int, of ref: MessageRef) async -> ResponseOutcome {
    let found: StoredMessage?
    do throws(NtfyError) {
      found = try await storedMessage(ref)
    } catch {
      return .failed(error)
    }
    guard let message = found?.message, message.actions.indices.contains(index) else {
      return ignored("no action \(index) on \(ref.topic)/\(ref.id)")
    }
    let action = message.actions[index]
    if action.kind == .answer {
      return await recorded { () async throws(NtfyError) in
        try await delivery.answer(topic: message.topic, id: message.id, option: action.label)
      }
    }
    let settings = await currentConfig()
    var reason: String?
    switch await decision(on: action, config: settings) {
    case .deny(let why):
      log("action \(index) denied: \(why)")
      return .denied(why)
    case .confirm(let why):
      reason = why
    case .allow:
      break
    }
    if let reason, !(await confirmer.confirm(reason, action: action.label)) {
      return .declined
    }
    do throws(NtfyError) {
      try await execute(action)
    } catch {
      log("action \(index) failed: \(error)")
      return .failed(error)
    }
    guard action.clear else { return .completed }
    return await recorded { () async throws(NtfyError) in
      try await delivery.acknowledge(topic: message.topic, id: message.id)
    }
  }

  /// `ActionPolicy`, plus the question for a request to the configured server on a private
  /// address, which only a lookup can tell.
  private func decision(on action: MessageAction, config: Config) async -> ActionDecision {
    let decision = ActionPolicy.evaluate(action, config: config)
    guard case .allow = decision, action.kind == .http, let url = action.url,
      let host = await privateOwnServerHost(url, config: config)
    else { return decision }
    return .confirm("request targets your ntfy server on a private address (\(host))")
  }

  /// Opens the link of a `view` action, sends the request of an `http` one, or copies the text of
  /// a `copy` one.
  private func execute(_ action: MessageAction) async throws(NtfyError) {
    if let call = HTTPCall(action) {
      try await runner.run(call)
      return
    }
    if action.kind == .copy, let value = action.value {
      guard await clipboard.write(value) else { throw .invalidResponse("text not copied") }
      return
    }
    guard action.kind == .view, let url = action.url, await openLink(url) else {
      throw .invalidResponse("link not opened")
    }
  }

  // MARK: Body

  private func open(_ content: NotificationContent) async -> ResponseOutcome {
    let ref = content.messageRef
    var opened = false
    if case .openURL(let url) = content.bodyAction { opened = await openLink(url) }
    if !opened { await presenter.show(topic: ref.topic, id: ref.id) }
    return await recorded { () async throws(NtfyError) in
      try await delivery.opened(topic: ref.topic, id: ref.id)
    }
  }

  /// Reading a question is no answer, so it is marked read only and stays open.
  private func openQuestion(_ ref: MessageRef) async -> ResponseOutcome {
    await presenter.show(topic: ref.topic, id: ref.id)
    return await recorded { () async throws(NtfyError) in
      try await inbox.markRead(topic: ref.topic, id: ref.id)
    }
  }

  // MARK: Buttons

  private func press(
    _ button: NotificationButton, of message: NtfyMessage
  ) async -> ResponseOutcome {
    switch button.action {
    case .acknowledge:
      return await recorded { () async throws(NtfyError) in
        try await delivery.acknowledge(topic: message.topic, id: message.id)
      }
    case .openURL(let url):
      guard await openLink(url) else { return .failed(.invalidResponse("link not opened")) }
      return await recorded { () async throws(NtfyError) in
        try await delivery.opened(topic: message.topic, id: message.id)
      }
    case .http, .copy, .answer:
      guard let index = button.actionIndex else { return ignored("no action behind \(button.id)") }
      return await run(actionAt: index, of: message.ref)
    }
  }

  // MARK: Helpers

  /// The host of `url` when it is the configured server under a name that does not point to public
  /// addresses only. The runner lets that origin through, so the question has to be asked here. A
  /// host that reads as private is `ActionPolicy`'s to judge.
  private func privateOwnServerHost(_ url: URL, config: Config) async -> String? {
    guard !config.allowPrivateNetworkActions, let server,
      ServerOrigin.parts(of: url) == ServerOrigin.parts(of: server),
      let host = url.host(), !NetworkHost.isPrivate(host)
    else { return nil }
    if let hosts, await HostSafety.resolvesToPublicAddresses(host, using: hosts) { return nil }
    return host
  }

  /// Opens `url` if the policy still allows it.
  private func openLink(_ url: URL) async -> Bool {
    guard let safe = URLPolicy.openable(url) else {
      log("link refused by policy")
      return false
    }
    return await opener.open(safe)
  }

  /// Nil for a message nobody knows; throws when the history could not be read and delivery has no
  /// record of its own, which is not the same.
  private func storedMessage(_ ref: MessageRef) async throws(NtfyError) -> StoredMessage? {
    do throws(NtfyError) {
      if let stored = try await inbox.message(topic: ref.topic, id: ref.id) { return stored }
    } catch {
      log("history lookup failed: \(error)")
      guard let unstored = await delivery.unstoredMessage(ref) else { throw error }
      return StoredMessage(message: unstored)
    }
    return await delivery.unstoredMessage(ref).map { StoredMessage(message: $0) }
  }

  private func recorded(_ write: () async throws(NtfyError) -> Void) async -> ResponseOutcome {
    do throws(NtfyError) {
      try await write()
      return .completed
    } catch {
      log("response not stored: \(error)")
      return .failed(error)
    }
  }

  private func currentConfig() async -> Config {
    do throws(NtfyError) {
      return try await config.load()
    } catch {
      log("config not loaded, using defaults: \(error)")
      return Config()
    }
  }

  private func ignored(_ reason: String) -> ResponseOutcome {
    log(reason)
    return .ignored(reason)
  }
}
