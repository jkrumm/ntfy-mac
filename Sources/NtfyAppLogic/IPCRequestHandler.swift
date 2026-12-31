import Foundation
import NtfyCore
import NtfyIPC

/// Answers the CLI's requests. It asks for the pipeline on every request instead of holding one,
/// so it keeps working across pipeline rebuilds; commands that need a pipeline answer
/// `app-unavailable` while there is none.
public struct IPCRequestHandler: Sendable {
  /// Local messages live under their own topic, so they never collide with a server's.
  public static let localTopic = Question.topic

  public typealias PipelineProvider = @Sendable () async -> PipelineHandles?

  let pipeline: PipelineProvider
  private let config: any ConfigStore
  let permissions: any NotificationPermissionProviding
  let clock: any NtfyCore.Clock
  /// Decides what wall-clock time the quiet hours mean.
  let calendar: Calendar
  private let loginItem: any LoginItemControlling
  let meeting: (any MeetingStateProviding)?
  private let updates: (any UpdateControlling)?
  private let log: @Sendable (String) -> Void

  public init(
    pipeline: @escaping PipelineProvider, config: any ConfigStore,
    permissions: any NotificationPermissionProviding, clock: any NtfyCore.Clock,
    loginItem: any LoginItemControlling, meeting: (any MeetingStateProviding)? = nil,
    updates: (any UpdateControlling)? = nil, calendar: Calendar = .autoupdatingCurrent,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.pipeline = pipeline
    self.config = config
    self.permissions = permissions
    self.clock = clock
    self.loginItem = loginItem
    self.meeting = meeting
    self.updates = updates
    self.calendar = calendar
    self.log = log
  }

  // swiftlint:disable:next cyclomatic_complexity
  public func handle(_ request: Request) async -> Response {
    switch request.command {
    case .ping: return .success(id: request.id)
    case .status: return await status(request)
    case .permission: return await permission(request)
    case .reconnect: return await reconnect(request)
    case .notify: return await notify(request)
    case .ack: return await ack(request)
    case .clear: return await clear(request)
    case .remind: return await remind(request)
    case .delete: return await delete(request)
    case .ackAll: return await ackAll(request)
    case .loginItem: return loginItemResponse(request)
    case .update: return await update(request)
    case .ask: return await ask(request)
    }
  }

  // MARK: Reads

  private func status(_ request: Request) async -> Response {
    let handles = await pipeline()
    let connection = await handles?.supervisor?.currentStatus ?? .stopped
    let stored = await currentConfig(handles)
    let result = StatusResult(
      connection: connection.ipcName, pausedUntil: activePause(in: stored),
      appVersion: Version.current, permission: await permissions.current().summary,
      meeting: await meetingSummary(stored.meeting), topics: await followedTopics(handles))
    return .success(id: request.id, result: ResultPayload(status: result))
  }

  /// The server's topics plus the local one; nil while that is not known.
  private func followedTopics(_ handles: PipelineHandles?) async -> [String]? {
    guard let handles else { return nil }
    guard let supervisor = handles.supervisor else { return [Self.localTopic] }
    let topics = await supervisor.subscribedTopics
    return topics.isEmpty ? nil : topics + [Self.localTopic]
  }

  /// What holds notifications back now because of a meeting: the override or, with the mode on,
  /// the detection.
  private func meetingSummary(_ settings: MeetingSettings) async -> MeetingSummary {
    let now = clock.now()
    let state = settings.effectiveState(detected: await meeting?.current() ?? .inactive, at: now)
    return MeetingSummary(
      active: state.isActive, reason: state.reason?.code, detail: state.reason?.detail,
      presenting: settings.isPresenting(at: now))
  }

  private func permission(_ request: Request) async -> Response {
    let summary = await permissions.current().summary
    return .success(id: request.id, result: ResultPayload(permission: summary))
  }

  /// The config delivery acts on, which keeps the last good one while the file is broken. The
  /// file itself is read only while no pipeline runs.
  func currentConfig(_ handles: PipelineHandles?) async -> Config {
    if let handles { return await handles.delivery.currentConfig() }
    do throws(NtfyError) {
      return try await config.load()
    } catch {
      log("config not read: \(error)")
      return Config()
    }
  }

  private func activePause(in stored: Config) -> Date? {
    stored.pausedUntil.flatMap { $0 > clock.now() ? $0 : nil }
  }

  // MARK: Actions

  private func reconnect(_ request: Request) async -> Response {
    guard let handles = await pipeline() else { return unavailable(request) }
    guard let supervisor = handles.supervisor else {
      return unavailableForGood(request, "no server is connected; run `ntfy-mac setup`")
    }
    await supervisor.restart()
    return .success(id: request.id)
  }

  private func notify(_ request: Request) async -> Response {
    guard let payload = request.notify else {
      return badRequest(request, "notify needs a non-empty body")
    }
    let accepted: NotifyValidation.Accepted
    switch NotifyValidation.check(payload) {
    case .failure(let rejection): return badRequest(request, rejection.message)
    case .success(let value): accepted = value
    }
    guard await permissions.current().isUsable else { return notAllowed(request) }
    guard let handles = await pipeline() else { return unavailable(request) }
    let paused = activePause(in: await currentConfig(handles)) != nil
    let message = NtfyMessage(
      id: "local-\(UUID().uuidString.lowercased())", topic: Self.localTopic, time: clock.now(),
      title: accepted.title, body: payload.body, priority: Priority(clamping: payload.priority),
      tags: payload.tags, click: payload.clickURL, sequenceID: payload.sequenceID)
    do throws(NtfyError) {
      try await handles.messages.post(message, dismissAfter: accepted.dismissAfter)
    } catch {
      return internalError(request, "notify", error)
    }
    let result = NotifyResult(posted: !paused, id: payload.sequenceID ?? message.id)
    return .success(id: request.id, result: ResultPayload(notify: result))
  }

  /// Clears a local notification by its key; the server's topics are cleared on the server.
  private func clear(_ request: Request) async -> Response {
    guard let target = request.clear, target.topic == Self.localTopic,
      TopicResolver.isValid(target.id)
    else { return badRequest(request, "clear needs the local topic and a valid key") }
    guard let messages = await pipeline()?.messages else { return unavailable(request) }
    do throws(NtfyError) {
      try await messages.clear(topic: target.topic, sequenceID: target.id)
    } catch {
      return internalError(request, "clear", error)
    }
    return .success(id: request.id)
  }

  private func ack(_ request: Request) async -> Response {
    guard let target = request.ack else { return badRequest(request, "ack needs topic and id") }
    guard let messages = await pipeline()?.messages else { return unavailable(request) }
    do throws(NtfyError) {
      let found = try await messages.acknowledge(topic: target.topic, id: target.id)
      return found ? .success(id: request.id) : notFound(request, target.topic, target.id)
    } catch {
      return internalError(request, "ack", error)
    }
  }

  private func ackAll(_ request: Request) async -> Response {
    guard let messages = await pipeline()?.messages else { return unavailable(request) }
    do throws(NtfyError) {
      let count = try await messages.acknowledgeAll(topic: request.ackAll?.topic)
      return .success(
        id: request.id, result: ResultPayload(ackAll: AckAllResult(acknowledged: count)))
    } catch {
      return internalError(request, "ack-all", error)
    }
  }

  private func remind(_ request: Request) async -> Response {
    guard let target = request.remind else {
      return badRequest(request, "remind needs topic, id and until")
    }
    guard let messages = await pipeline()?.messages else { return unavailable(request) }
    do throws(NtfyError) {
      let found = try await messages.remind(topic: target.topic, id: target.id, until: target.until)
      return found ? .success(id: request.id) : notFound(request, target.topic, target.id)
    } catch {
      return internalError(request, "remind", error)
    }
  }

  private func delete(_ request: Request) async -> Response {
    guard let target = request.delete else { return badRequest(request, "delete needs a topic") }
    guard let messages = await pipeline()?.messages else { return unavailable(request) }
    do throws(NtfyError) {
      guard let id = target.id else {
        let count = try await messages.deleteAll(topic: target.topic)
        return .success(id: request.id, result: ResultPayload(delete: DeleteResult(deleted: count)))
      }
      guard try await messages.delete(topic: target.topic, id: id) else {
        return notFound(request, target.topic, id)
      }
      return .success(id: request.id, result: ResultPayload(delete: DeleteResult(deleted: 1)))
    } catch {
      return internalError(request, "delete", error)
    }
  }

  /// A probe or the interactive flow. When updating is not possible the answer is a success
  /// that carries the reason; no check runs then.
  private func update(_ request: Request) async -> Response {
    guard let updates else { return unavailableForGood(request, "this build has no updater") }
    guard let payload = request.update else { return badRequest(request, "update needs check") }
    var status = await updates.status()
    if status.reason == nil {
      if payload.check {
        do throws(NtfyError) {
          status = try await updates.probe()
        } catch {
          return internalError(request, "update check", error)
        }
      } else {
        status = await updates.startInteractive()
      }
    }
    return .success(id: request.id, result: ResultPayload(update: status.payload))
  }

  /// Reads the registration, or changes it first when the request says so.
  private func loginItemResponse(_ request: Request) -> Response {
    var state = loginItem.state()
    let action = request.loginItem?.action ?? .status
    if action != .status {
      do throws(NtfyError) {
        state = try loginItem.setEnabled(action == .enable)
      } catch {
        return internalError(request, "login-item", error)
      }
    }
    return .success(
      id: request.id, result: ResultPayload(loginItem: LoginItemResult(state: state.rawValue)))
  }

  // MARK: Helpers

  /// The pipeline is being rebuilt and nothing was carried out, so the CLI asks again.
  func unavailable(_ request: Request) -> Response {
    .failure(
      id: request.id, code: .appUnavailable,
      message: "ntfy-mac is restarting; try again in a moment")
  }

  private func unavailableForGood(_ request: Request, _ message: String) -> Response {
    .failure(id: request.id, code: .appUnavailable, message: message, permanent: true)
  }

  func badRequest(_ request: Request, _ message: String) -> Response {
    .failure(id: request.id, code: .badRequest, message: message)
  }

  private func notFound(_ request: Request, _ topic: String, _ id: String) -> Response {
    .failure(id: request.id, code: .notFound, message: "no message \(topic)/\(id) in the history")
  }

  func internalError(_ request: Request, _ what: String, _ error: NtfyError) -> Response {
    log("\(what) failed: \(String(describing: error))")
    return .failure(id: request.id, code: .internalError, message: "\(what) failed")
  }
}

extension UpdateStatus {
  fileprivate var payload: UpdateStatusPayload {
    UpdateStatusPayload(
      channel: channel.rawValue, currentVersion: currentVersion, latestVersion: latestVersion,
      updateAvailable: updateAvailable, reason: reason?.rawValue)
  }
}

extension NotificationPermission {
  fileprivate var summary: PermissionSummary {
    PermissionSummary(
      usable: isUsable, problems: problems.map { PermissionIssue(code: $0.code, hint: $0.hint) })
  }
}

extension ConnectionStatus {
  /// The stable lowercase name `ntfy-mac status` reports.
  fileprivate var ipcName: String {
    switch self {
    case .stopped: "stopped"
    case .connecting: "connecting"
    case .connected: "connected"
    case .backingOff: "backing-off"
    case .noTopics: "no-topics"
    case .offline: "offline"
    case .paused: "paused"
    case .halted: "halted"
    }
  }
}
