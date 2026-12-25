import Foundation
import NtfyCore

/// Posts the digest of what was missed when the user comes back to the Mac or opens the History
/// window. It follows `SystemEvents`, asks `ReturnPolicy` whether a digest is due, builds it with
/// `DigestBuilder` and shows it through the poster. It never touches delivery: a failing model
/// costs a plainer text, a failing poster costs the digest, nothing else.
///
/// After a return the stream first has to catch up on what was missed, so the digest waits for the
/// next `.connected` (published once the catch-up is stored), at most `catchUpLimit`. When the limit
/// ends first and the server is not connected, the digest is dropped and its window goes into the
/// next one. One digest at a time: while one waits or is built, another return or an opened window starts none.
public actor AwayDigestRunner {
  /// A fresh status stream; it starts with the current status, as `StreamSupervisor.status` does.
  public typealias StatusSource = @Sendable () -> AsyncStream<ConnectionStatus>

  /// How long a digest waits for the catch-up. A display sleep keeps the connection, so no new
  /// `.connected` may ever come; the limit leaves room for a failed first attempt and its retry.
  public static let catchUpLimit: Duration = .seconds(30)

  private let events: any SystemEvents
  private let config: any ConfigStore
  private let inbox: any HistoryInbox
  private let summarizers: SummarizerProvider
  private let poster: any NotificationPoster
  private let status: StatusSource?
  private let clock: any Clock
  private let meeting: (any MeetingStateProviding)?
  private let calendar: Calendar
  private let log: @Sendable (String) -> Void
  private var policy: ReturnPolicy
  /// True from the moment a digest is due until it is posted or dropped.
  private var building = false
  private var task: Task<Void, Never>?
  /// The digest that waits for the catch-up, apart from the event loop so events keep their time.
  private var pending: Task<Void, Never>?

  /// - Parameter status: nil without a server connection (the local pipeline): nothing to wait for.
  public init(
    events: any SystemEvents, config: any ConfigStore, inbox: any HistoryInbox,
    summarizers: SummarizerProvider, poster: any NotificationPoster,
    status: StatusSource?, clock: any Clock,
    meeting: (any MeetingStateProviding)? = nil, calendar: Calendar = .autoupdatingCurrent,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.events = events
    self.config = config
    self.inbox = inbox
    self.summarizers = summarizers
    self.poster = poster
    self.status = status
    self.clock = clock
    self.meeting = meeting
    self.calendar = calendar
    self.log = log
    policy = ReturnPolicy(now: clock.now())
  }

  /// Starts following the system events. Idempotent.
  public func start() {
    guard task == nil else { return }
    let stream = events.events()
    task = Task { [weak self] in
      for await event in stream {
        await self?.process(event)
      }
    }
  }

  /// Ends the event loop, then a waiting digest, which posts nothing.
  public func stop() async {
    task?.cancel()
    await task?.value
    task = nil
    pending?.cancel()
    await pending?.value
    pending = nil
  }

  /// The History window or the menu bar was opened. Without a connection the missed messages may
  /// not be stored yet, so the look does not count and the window stays.
  public func windowOpened() async {
    let settings = await currentConfig().summary
    let connection = await currentStatus()
    if let connection, connection != .connected { return }
    guard !building, let since = policy.windowOpened(now: clock.now(), settings: settings)
    else { return }
    building = true
    await post(since: since)
  }

  /// One system event; `start` feeds it from the stream, tests call it directly.
  public func process(_ event: SystemEvent) async {
    let settings = await currentConfig().summary
    guard let since = policy.handle(event, now: clock.now(), settings: settings), !building
    else { return }
    building = true
    guard let updates = status?() else {
      await post(since: since)
      return
    }
    pending = Task { [clock] in
      let caughtUp = await Self.waitForCatchUp(updates, clock: clock)
      await self.finishWait(since: since, caughtUp: caughtUp)
    }
  }

  /// Without a catch-up, a connection that stayed up (a display sleep) still posts. Otherwise the
  /// missed messages are not stored yet, so the window stays where it is.
  private func finishWait(since: Date, caughtUp: Bool) async {
    var complete = caughtUp
    if !complete { complete = await currentStatus() == .connected }
    guard complete else {
      log("digest left for the next return: not connected")
      building = false
      return
    }
    await post(since: since)
  }

  private func currentStatus() async -> ConnectionStatus? {
    guard let updates = status?() else { return nil }
    for await update in updates { return update }
    return nil
  }

  /// True on the first `.connected` after the replayed current status; false after
  /// `catchUpLimit` or when the task is cancelled.
  private static func waitForCatchUp(
    _ updates: AsyncStream<ConnectionStatus>, clock: any Clock
  ) async -> Bool {
    await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        for await update in updates.dropFirst() where update == .connected { return true }
        return false
      }
      group.addTask {
        try? await clock.sleep(for: catchUpLimit)
        return false
      }
      let caughtUp = await group.next() ?? false
      group.cancelAll()
      return caughtUp
    }
  }

  private func isHeld(_ config: Config) async -> Bool {
    let state = await meeting?.current() ?? .inactive
    let known = await meeting?.hasReading() ?? true
    return DigestHold.holds(
      config, meeting: state, meetingKnown: known, now: clock.now(), calendar: calendar)
  }

  private func currentConfig() async -> Config {
    (try? await config.load()) ?? Config()
  }

  /// Builds and posts the digest `building` was set for, with the config and the hold of now.
  private func post(since: Date) async {
    defer { building = false }
    guard !Task.isCancelled else { return }
    let config = await currentConfig()
    guard config.summary.isConfigured else { return }
    guard await !isHeld(config) else {
      log("digest held back by a pause, quiet hours or a meeting")
      return
    }
    let builder = DigestBuilder(inbox: inbox, log: log)
    // The next window starts here, not after the model has answered: a message stored meanwhile is
    // not in this digest.
    let collectedAt = clock.now()
    let messages: [StoredMessage]
    do throws(NtfyError) {
      messages = try await builder.collect(since: since, config: config, includingQueued: true)
    } catch {
      log("digest not collected: \(error)")
      return
    }
    guard messages.count >= config.summary.minMessages else { return }
    let summarizer = await summarizers.summarizer(for: config)
    let digest = await builder.digest(of: messages, config: config, summarizer: summarizer)
    do throws(NtfyError) {
      try await poster.postDigest(title: digest.title, body: digest.text)
      policy.markChecked(at: collectedAt)
    } catch {
      log("digest not posted: \(error)")
    }
  }
}
