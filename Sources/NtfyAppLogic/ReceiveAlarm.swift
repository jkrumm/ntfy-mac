import Foundation
import NtfyCore

/// Says once that the app receives nothing. It follows the running pipeline through
/// `PipelineSource`: when the stream is halted (retrying cannot fix it), the history cannot be
/// opened or the saved token is for another server for `delay`, it posts one notification with
/// the reason, and no other until messages could arrive again.
///
/// It has its own poster, because without a history there is no pipeline to take one from. Like the
/// away digest it keeps to a pause, quiet hours and meetings (`DigestHold`): it asks again every
/// `delay` until none holds. A post that fails is tried again the same way.
public actor ReceiveAlarm {
  public static let delay: Duration = .seconds(2 * 60)
  public static let title = "ntfy-mac stopped receiving"

  private enum Reception {
    case receiving
    /// Connecting, waiting for a retry or the network: neither broken for good nor recovered.
    case undecided
    case broken(reason: String)
  }

  private let source: any PipelineSource
  private let poster: any NotificationPoster
  private let config: any ConfigStore
  private let meeting: any MeetingStateProviding
  private let clock: any NtfyCore.Clock
  private let calendar: Calendar
  private let log: @Sendable (String) -> Void
  private var reason = ""
  private var announced = false
  private var lastGoodConfig = Config()
  private var following: Task<Void, Never>?
  private var statusTask: Task<Void, Never>?
  private var countdown: Task<Void, Never>?

  public init(
    source: any PipelineSource, poster: any NotificationPoster, config: any ConfigStore,
    meeting: any MeetingStateProviding, clock: any NtfyCore.Clock,
    calendar: Calendar = .autoupdatingCurrent, log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.source = source
    self.poster = poster
    self.config = config
    self.meeting = meeting
    self.clock = clock
    self.calendar = calendar
    self.log = log
  }

  /// Subscribes first, then attaches, so a rebuild during startup is not missed. Idempotent.
  public func start() {
    guard following == nil else { return }
    let rebuilds = source.rebuilds()
    following = Task {
      // A pause set before the file breaks still counts.
      _ = await currentConfig()
      await attach()
      for await _ in rebuilds { await attach() }
    }
  }

  public func stop() {
    for task in [following, statusTask, countdown] { task?.cancel() }
    following = nil
    statusTask = nil
    countdown = nil
  }

  // MARK: Following

  private func attach() async {
    statusTask?.cancel()
    statusTask = nil
    let handles = await source.current()
    let failure = await source.historyFailure()
    let server = await source.tokenNeeded()
    guard !Task.isCancelled else { return }
    guard let handles else {
      note(failure.map { .broken(reason: ConnectionSummary.reason(forHistory: $0)) } ?? .undecided)
      return
    }
    // The local pipeline has no stream: nothing is expected from a server, unless one is
    // configured and only its token is missing.
    guard let supervisor = handles.supervisor else {
      return note(
        server.map { .broken(reason: ConnectionSummary.reason(tokenFor: $0)) } ?? .receiving)
    }
    statusTask = Task {
      for await status in supervisor.status {
        guard !Task.isCancelled else { return }
        note(Self.reception(status))
      }
    }
  }

  private static func reception(_ status: ConnectionStatus) -> Reception {
    switch status {
    // Nothing is expected without a topic.
    case .connected, .noTopics: .receiving
    case .halted(let error): .broken(reason: ConnectionSummary.reason(for: error))
    case .stopped, .connecting, .backingOff, .offline, .paused: .undecided
    }
  }

  private func note(_ reception: Reception) {
    switch reception {
    case .broken(let why):
      reason = why
      guard !announced, countdown == nil else { return }
      countdown = Task { await self.announceWhenDue() }
    case .undecided:
      cancelCountdown()
    case .receiving:
      cancelCountdown()
      announced = false
    }
  }

  private func cancelCountdown() {
    countdown?.cancel()
    countdown = nil
  }

  // MARK: Announcing

  private func announceWhenDue() async {
    while !announced {
      do { try await clock.sleep(for: Self.delay) } catch { return }
      let held = await isHeld()
      guard !Task.isCancelled else { return }
      if !held { await announce() }
    }
  }

  private func announce() async {
    // Set before the post: a recovery while it runs must be able to reset it.
    announced = true
    do throws(NtfyError) {
      try await poster.postDigest(title: Self.title, body: "\(reason).", messages: [])
    } catch {
      announced = false
      log("\"stopped receiving\" not posted: \(error)")
    }
  }

  private func isHeld() async -> Bool {
    let stored = await currentConfig()
    return DigestHold.holds(
      stored, meeting: await meeting.current(), meetingKnown: await meeting.hasReading(),
      now: clock.now(), calendar: calendar)
  }

  /// The config delivery acts on, which keeps the last good one while the file is broken. Without a
  /// pipeline the file is read here, and the last good reading stands in the same way.
  private func currentConfig() async -> Config {
    if let handles = await source.current() {
      lastGoodConfig = await handles.delivery.currentConfig()
      return lastGoodConfig
    }
    do throws(NtfyError) {
      lastGoodConfig = try await config.loadChecked()
    } catch {
      log("config not read, keeping the last good one: \(error)")
    }
    return lastGoodConfig
  }
}
