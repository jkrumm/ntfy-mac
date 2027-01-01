import Foundation
import NtfyCore

/// A return after which nothing new needs the user: how much came, and since when.
public struct CalmReturn: Sendable, Hashable {
  public let count: Int
  public let since: Date

  public init(count: Int, since: Date) {
    self.count = count
    self.since = since
  }
}

/// Posts the digest of what was missed when the user comes back to the Mac. It follows
/// `SystemEvents`, asks `ReturnPolicy` whether a digest is due, builds it with `DigestBuilder` and
/// shows it through the poster, but only when something that is open has a message since the user
/// last looked or got a digest. Otherwise the return is calm: nothing is posted, and the menu bar
/// panel says once how much came. While the digest speaks for an absence, it also claims the
/// delivery's summary of missed messages.
///
/// After a return the stream first has to catch up on what was missed, so the digest waits for the
/// next `.connected` (published once the catch-up is stored), at most `catchUpLimit`. When the limit
/// ends first and the server is not connected, the digest is dropped and its window goes into the
/// next one. One digest at a time: while one waits or is built, another return starts none.
/// A digest with enough routine groups may end with one line by the summarizer of
/// `summary.engine`; the digest waits for it, at most `AwayDigest.lineLimit`.
/// A sentence that waits in `GapNotice` becomes the first line of a posted digest.
public actor AwayDigestRunner: MissedSummaryOwner {
  /// A fresh status stream; it starts with the current status, as `StreamSupervisor.status` does.
  public typealias StatusSource = @Sendable () -> AsyncStream<ConnectionStatus>

  /// How long a digest waits for the catch-up. A display sleep keeps the connection, so no new
  /// `.connected` may ever come; the limit leaves room for a failed first attempt and its retry.
  public static let catchUpLimit: Duration = .seconds(30)

  private let events: any SystemEvents
  private let config: any ConfigStore
  private let inbox: any HistoryInbox
  private let poster: any NotificationPoster
  private let record: any DigestRecording
  private let status: StatusSource?
  private let clock: any Clock
  private let meeting: (any MeetingStateProviding)?
  private let gap: GapNotice?
  private let summarizers: SummarizerProvider
  private let calendar: Calendar
  private let log: @Sendable (String) -> Void
  private var policy = ReturnPolicy()
  /// Where the window of the running absence starts, read as it began.
  private var absenceWindow: Date?
  /// The window of a digest that was held, dropped or not posted, when nothing was ever recorded.
  private var unsettled: Date?
  /// When this runner last settled a digest.
  private var settledAt: Date?
  private var calm: CalmReturn?
  /// True from the moment a digest is due until it is posted or dropped.
  private var building = false
  /// True from the moment a digest is due until its messages are collected.
  private var waiting = false
  private var task: Task<Void, Never>?
  /// The digest that waits for the catch-up, apart from the event loop so events keep their time.
  private var pending: Task<Void, Never>?

  /// - Parameter status: nil without a server connection (the local pipeline): nothing to wait for.
  public init(
    events: any SystemEvents, config: any ConfigStore, inbox: any HistoryInbox,
    poster: any NotificationPoster, record: any DigestRecording,
    status: StatusSource?, clock: any Clock, summarizers: SummarizerProvider,
    meeting: (any MeetingStateProviding)? = nil, gap: GapNotice? = nil,
    calendar: Calendar = .autoupdatingCurrent,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.events = events
    self.config = config
    self.inbox = inbox
    self.poster = poster
    self.record = record
    self.status = status
    self.clock = clock
    self.meeting = meeting
    self.gap = gap
    self.summarizers = summarizers
    self.calendar = calendar
    self.log = log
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

  /// The History window or the menu bar was opened.
  public func windowOpened() {
    policy.windowOpened(now: clock.now())
  }

  /// The last calm return, handed out once.
  public func takeCalm() -> CalmReturn? {
    defer { calm = nil }
    return calm
  }

  public func claims() async -> Bool {
    let config = await currentConfig()
    guard config.summary.enabled, await !isHeld(config) else { return false }
    return waiting || policy.isLongAbsence(now: clock.now(), settings: config.summary)
  }

  /// One system event; `start` feeds it from the stream, tests call it directly.
  public func process(_ event: SystemEvent) async {
    let settings = await currentConfig().summary
    let wasAway = policy.awaySince != nil
    guard let left = policy.handle(event, now: clock.now(), settings: settings) else {
      if !wasAway, let start = policy.awaySince {
        absenceWindow = await record.lastSeen() ?? unsettled ?? start
      }
      return
    }
    guard !building else { return }
    let since = absenceWindow ?? left
    building = true
    waiting = true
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
      unsettled = since
      building = false
      waiting = false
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

  /// Builds the digest `building` was set for, with the config and the hold of now, and posts it
  /// or settles the return as calm.
  private func post(since window: Date) async {
    defer {
      building = false
      waiting = false
    }
    guard !Task.isCancelled else { return }
    let config = await currentConfig()
    guard config.summary.enabled else { return }
    // A digest settled during this absence has already covered its part of the window.
    let since = max(window, settledAt ?? window)
    guard await !isHeld(config) else {
      log("digest held back by a pause, quiet hours or a meeting")
      unsettled = since
      return
    }
    // The next window starts here: a message stored from now on is not in this digest.
    waiting = false
    let collectedAt = clock.now()
    let digest: AwayDigest
    do throws(NtfyError) {
      digest = try await DigestBuilder(inbox: inbox).digest(
        since: since, config: config, now: collectedAt, calendar: calendar, includingQueued: true)
    } catch {
      log("digest not collected: \(error)")
      unsettled = since
      return
    }
    let open = digest.glance.open + digest.glance.older
    if open.contains(where: { $0.last > since }) {
      guard await show(digest, config: config) else {
        unsettled = since
        return
      }
      calm = nil
    } else {
      calm = digest.count > 0 ? CalmReturn(count: digest.count, since: since) : nil
    }
    unsettled = nil
    settledAt = collectedAt
    await record.digestSettled(at: collectedAt)
  }

  /// Posts the digest, with the extra line when there is one. False when it was not posted.
  private func show(_ digest: AwayDigest, config: Config) async -> Bool {
    let digest = await digest.addingLine(clock: clock) { [summarizers] in
      await summarizers.summarizer(for: config)
    }
    if case .missing(let reason) = digest.extraLine { log("digest without its line: \(reason)") }
    // Asking can take `lineLimit`: the runner may have stopped, or a hold begun.
    guard !Task.isCancelled else { return false }
    let current = await currentConfig()
    guard current.summary.enabled, await !isHeld(current) else {
      log("digest held back while it waited for its line")
      return false
    }
    let taken = await gap?.take()
    var body = digest.text
    if let taken { body = "\(GapNotice.sentence(taken, calendar: calendar))\n\(body)" }
    do throws(NtfyError) {
      try await poster.postDigest(title: AwayDigest.title, body: body, messages: digest.messages)
      return true
    } catch {
      log("digest not posted: \(error)")
      // A refused digest hands its gap back, so the notice still says it.
      if let taken { await gap?.restore(taken) }
      return false
    }
  }
}
