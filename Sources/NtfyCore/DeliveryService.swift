import Foundation

/// Turns stored messages into notifications and looks after them until the user is done.
///
/// - Posts go through a paced priority queue (`DeliveryQueue`) drained by one task that sleeps on
///   the injected `Clock`.
/// - A message counts as shown only when `poster.post` returned; then the history is told
///   (`markNotified`). One whose retries ran out stays unnotified, and `reconcile` picks it up
///   on the next boot. The queue itself is not persisted.
/// - After a post, an auto-dismiss timer and, for urgent messages, a re-alert timer run until
///   the user acknowledges, opens, or the server withdraws the message.
/// - While `Config.pausedUntil` is in the future nothing is posted: messages stay unnotified in the
///   history, and the first moment the pause is over (its end, or `recheckHold` after the config
///   cleared it) `reconcile` shows them under `MissedMessagePolicy`. When quiet hours or a
///   meeting still hold then, only what those let through is handed over, once per ended pause
///   (`releaseAfterPause`); the rest waits for their end.
/// - Quiet hours (`Config.quietHours`) hold messages back the same way, except priority 5 when the
///   urgent bypass is on. When the window ends, `reconcile` shows what was held: as one summary
///   with `digest`, else individually. A manual pause that outlasts the window wins; one
///   reconcile covers both.
/// - A summary at the end of a hold never counts a message that needs an acknowledgement and is
///   younger than `reAlertResumeLimit`: it is shown on its own, with its re-alerts.
/// - While a meeting is going on (`Config.meeting`: detected with `mode` `pause`, or the manual
///   override) messages are held back like quiet hours, priority 5 excepted with the urgent
///   bypass. The end of the meeting is not a time: the meeting source's change signal, the
///   override's end or `recheckHold` wakes the service, and `reconcile` shows what was
///   held as one summary that says it came in during a meeting. Local messages (`notify`)
///   are exempt, as with quiet hours.
/// - A topic that is muted, or a message below the topic's minimum priority, is stored and marked
///   notified without a notification, so a later reconcile never shows it.
/// - While nobody is at the Mac (the displays are asleep, `SystemEvent.screensDidSleep`) a
///   banner is posted but not seen, and a re-alert tick would spend one of the limited repeats on
///   an empty room. The tick is held instead; when the displays wake, every notification that
///   needs an acknowledgement and was posted or due while away is posted again with a full
///   repeat budget (`DeliveryService+Presence`). The auto-dismiss of priority 3 and higher is
///   held the same way and gets its full time again, so the banner is not gone unseen.
/// - Reminders that came due in the history are shown again. One timer (`DeliveryService+Wake`)
///   sleeps until the next reminder, the end of a timed hold or a retry; with none of them there
///   is no timer. Everything that changes a reminder goes through the service, so it reads the
///   next time again. A wake of the Mac or a changed clock does too, which is also when a write
///   by another program is noticed.
///
/// The actor owns all mutable state. Every `await` that can interleave with a user response or a
/// server withdrawal re-checks what it assumed afterwards; see `InFlight`.
public actor DeliveryService: Delivering {
  /// How long after a failure it is tried again; the last delay repeats until it works.
  public static let retryDelays: [Duration] = [
    .seconds(30), .seconds(60), .seconds(120), .seconds(300),
  ]
  /// `reconcile` resumes re-alerting only for messages younger than this (seconds); older ones
  /// stay unacknowledged in history but quiet.
  public static let reAlertResumeLimit: TimeInterval = 24 * 60 * 60
  /// Most rows `reconcile` looks at.
  static let reconcileLimit = 1000

  /// Only a banner of this priority or higher waits for the displays; below it is noise by the
  /// sender's choice and goes on time.
  static let heldDismissMinPriority = 3

  /// An auto-dismiss waiting for the displays to wake, with its full time to run again.
  struct HeldDismissal {
    let generation: Int
    let ref: MessageRef
    let priority: Priority
    let fullTime: TimeInterval
  }

  /// The message whose `poster.post` is running, which a withdrawal can overtake.
  struct InFlight {
    let ref: MessageRef
    let identifier: String
    var fate = InFlightFate.keep
  }

  let poster: any NotificationPoster
  let history: any HistoryStore
  let inbox: any HistoryInbox
  let configStore: any ConfigStore
  let clock: any Clock
  /// Decides what wall-clock time the quiet hours mean.
  let calendar: Calendar
  /// The detected meeting state; nil where the app has no detection (the CLI's one-shot uses).
  let meeting: (any MeetingStateProviding)?
  /// Where the displays going dark and waking come from; nil where nothing watches the screen.
  let presence: (any SystemEvents)?
  let log: @Sendable (String) -> Void
  /// Lines that hold no message content or error text, safe to keep in the system log.
  let trace: @Sendable (String) -> Void

  var queue: DeliveryQueue
  var timers = DeliveryTimers()
  /// Auto-dismisses that came due while nobody was there. The timer entry stays, so whatever
  /// cancels a timer (acknowledge, withdraw, a newer version) also drops the held one.
  var heldDismissals: [DeliveryTimers.Key: HeldDismissal] = [:]
  var inFlight: InFlight?
  /// How often `deliver` queued each notification, so a suspended `retire` sees a newer version.
  private var deliveries: [String: Int] = [:]
  var drainTask: Task<Void, Never>?
  var meetingTask: Task<Void, Never>?
  var presenceTask: Task<Void, Never>?
  /// Nil where nothing but the delivery announces missed messages.
  var summaryOwner: (any MissedSummaryOwner)?
  var isFiringReminders = false
  /// Set by a call that came while reminders were being fired.
  var fireAgain = false
  /// Set by `start`; reminders and retries are only timed from then on.
  var started = false
  /// The one sleeping timer, and those that fired and are still at work.
  var sleepTask: Task<Void, Never>?
  var firedTasks: [Int: Task<Void, Never>] = [:]
  var wakeGeneration = 0
  /// The end of a timed hold.
  var resumeAt: Date?
  /// The earliest reminder that was not due at the last read.
  var nextReminderAt: Date?
  var troubles: Set<Trouble> = []
  var retryAt: Date?
  /// Retries since everything last worked; picks the delay.
  var retries = 0
  /// How the reconcile that could not read the history was to announce.
  var retryAnnouncement = Announcement.byAge
  /// Set when a post was held back by `Config.pausedUntil`; the resume reconciles once.
  var heldBack = false
  /// Set when quiet hours (not only a pause) held something back; the resume then digests.
  var quietHeld = false
  /// Set when a meeting held something back; the resume then summarises it as such.
  var meetingHeldBack = false
  /// Set when a manual pause held something back, until what the remaining holds let through was
  /// handed over once.
  var pauseHeldBack = false
  /// Identifiers of `deliverLocal` messages, which topic settings, quiet hours
  /// and meetings do not apply to.
  /// Entries stay for the process lifetime: a handful of explicit `notify` calls.
  var localIdentifiers: Set<String> = []
  /// Auto-dismiss seconds for locally posted messages (`deliverLocal`), by notification
  /// identifier. Like `localIdentifiers` they stay for the process lifetime: a retry, a repeat and
  /// `reconcile` need them again.
  var dismissOverrides: [String: TimeInterval] = [:]
  /// Reminders handed to the queue and not yet shown or given up on, each with the time it shows.
  var queuedReminders: [MessageRef: Date] = [:]
  /// Reminders that were shown but could not be cleared in the history, each with the time that
  /// was shown; that time is never shown again.
  var unclearedReminders: [MessageRef: Date] = [:]
  /// Reminders whose clear committed through a time. A due read taken before that commit can still list them.
  var clearedReminders: [MessageRef: Date] = [:]
  /// Messages that need no notification any more: shown, alone or in a summary, or suppressed. The
  /// history keeps this too, except for a message it could not store (`stored`).
  var settled = RecentRefs()
  /// Handed over and not in the history: the end of a hold and a click find them here.
  var unstoredMessages: [NtfyMessage] = []
  /// Acknowledged before the history had them; it is told once they are stored.
  var acknowledgedUnstored = RecentRefs()
  /// The answers being stored and the questions being withdrawn.
  var questions = QuestionTraffic()
  /// What the summary covers whose post is running.
  var summaryInFlight: [MessageRef] = []
  var stopped = false
  /// False from the displays going dark until they wake.
  var attended = true
  /// Notification identifiers that need an acknowledgement and were posted, or came due for a
  /// re-alert, while nobody was there.
  var owedWhileAway: Set<String> = []
  /// The last config that loaded; it stands in while the file is broken.
  private var lastGoodConfig: Config?

  public init(
    poster: any NotificationPoster, history: any HistoryStore, inbox: any HistoryInbox,
    config: any ConfigStore, clock: any Clock, minimumInterval: TimeInterval = 1.5,
    calendar: Calendar = .autoupdatingCurrent, meeting: (any MeetingStateProviding)? = nil,
    presence: (any SystemEvents)? = nil,
    log: @escaping @Sendable (String) -> Void = { _ in },
    trace: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.poster = poster
    self.history = history
    self.inbox = inbox
    configStore = config
    self.clock = clock
    self.calendar = calendar
    self.meeting = meeting
    self.presence = presence
    self.log = log
    self.trace = trace
    queue = DeliveryQueue(minimumInterval: minimumInterval)
  }

  // MARK: Lifecycle

  /// Fires what is due, arms the timer and, with a meeting source, watches for the end of a
  /// meeting. Idempotent.
  public func start() async {
    guard !stopped, !started else { return }
    started = true
    if let presence {
      let events = presence.events()
      // Read after subscribing, so a wake in between still arrives as an event.
      if presence.displaysAsleep { attended = false }
      presenceTask = Task {
        for await event in events { await self.handlePresence(event) }
      }
    }
    if let meeting {
      meetingTask = Task {
        for await _ in meeting.changes() { await self.wake() }
      }
    }
    await wake()
  }

  /// Cancels every task the service owns and returns once none is left running. Queued
  /// notifications are dropped (`reconcile` finds them again on the next boot).
  public func shutdown() async {
    guard !stopped else { return }
    stopped = true
    queue.removeAll { _ in true }
    let tasks =
      [drainTask, sleepTask, meetingTask, presenceTask].compactMap { $0 }
      + Array(firedTasks.values) + timers.cancelAll()
    drainTask = nil
    sleepTask = nil
    firedTasks = [:]
    meetingTask = nil
    presenceTask = nil
    for task in tasks { task.cancel() }
    for task in tasks { await task.value }
  }

  // MARK: Delivering

  public func deliver(_ message: NtfyMessage) {
    guard !stopped, !isPending(MessageRef(topic: message.topic, id: message.id)) else { return }
    dropSuperseded(by: message)
    deliveries[message.notificationIdentifier, default: 0] += 1
    queue.enqueue(.message(message, repeatsLeft: nil))
    startDraining()
  }

  /// Queues a message that did not come from the server (the CLI's `notify`). `dismissAfter`
  /// replaces the configured auto-dismiss of its priority for this one notification; 0 means
  /// never.
  ///
  /// A later call with the same identifier replaces the earlier one, its dismiss time included.
  ///
  /// A local message is an explicit action of the user, so topic settings (mute, minimum
  /// priority), quiet hours and meetings do not apply to it. A manual pause still holds it back.
  public func deliverLocal(_ message: NtfyMessage, dismissAfter: TimeInterval?) {
    localIdentifiers.insert(message.notificationIdentifier)
    dismissOverrides[message.notificationIdentifier] = dismissAfter
    deliver(message)
  }

  public func announceMissed(_ messages: [NtfyMessage]) async {
    await announce(messages, as: .byAge)
  }

  /// Messages the topic settings suppress are marked notified and left out of every mode.
  func announce(_ messages: [NtfyMessage], as announcement: Announcement) async {
    let settled = await settleSuppressed(messages)
    var fresh = settled.fresh
    // `.each` shows every message anyway.
    if announcement != .each { fresh = await deliverMustAcknowledge(fresh) }
    let decision =
      switch announcement {
      case .byAge: MissedMessagePolicy.decide(fresh, now: clock.now())
      case .summary, .meetingSummary: Self.digest(fresh)
      case .each: MissedMessageDecision.individual(fresh)
      }
    switch decision {
    case .individual(let toShow):
      for message in toShow { deliver(message) }
    case .summary(let count, let oldestTopic):
      guard !stopped else { return }
      await summarize(
        fresh, count: count, oldestTopic: oldestTopic,
        cause: announcement == .meetingSummary ? .meeting : .away)
    case .silent:
      await retire(replacedBy: fresh)
      for message in fresh { await markNotified(MessageRef(topic: message.topic, id: message.id)) }
    }
    // Last, so it also drops an older version of the batch that was delivered above.
    await retire(replacedBy: settled.suppressed)
  }

  // MARK: Shared helpers

  /// Messages that replace a notification without being shown (in a summary, silenced or
  /// suppressed) take the earlier version with them: queued posts, timers and what is on screen.
  /// Only the newest version of its sequence does: a newer one, in this batch or live meanwhile,
  /// is delivered itself. With the history unreadable the earlier notification stays.
  func retire(replacedBy unshown: [NtfyMessage]) async {
    for message in unshown {
      let identifier = message.notificationIdentifier
      let delivered = deliveries[identifier]
      do throws(NtfyError) {
        guard try await inbox.message(topic: message.topic, id: message.id) != nil else { continue }
      } catch {
        log("history not read, keeping the earlier notification: \(error)")
        continue
      }
      // The read suspends: a newer version delivered meanwhile keeps its notification.
      guard deliveries[identifier] == delivered else { continue }
      forget(identifier: identifier)
      owedWhileAway.remove(identifier)
      await poster.remove(identifiers: [identifier])
    }
  }

  /// The messages that are not already pending, split by whether the topic settings suppress
  /// them; the suppressed ones are marked notified.
  private func settleSuppressed(
    _ messages: [NtfyMessage]
  ) async -> (fresh: [NtfyMessage], suppressed: [NtfyMessage]) {
    let config = await currentConfig()
    var fresh: [NtfyMessage] = []
    var suppressed: [NtfyMessage] = []
    for message in messages {
      let ref = MessageRef(topic: message.topic, id: message.id)
      guard !isPending(ref) else { continue }
      if config.suppresses(message) || message.isExpiredQuestion(at: clock.now()) {
        await markNotified(ref)
        suppressed.append(message)
      } else {
        fresh.append(message)
      }
    }
    return (fresh, suppressed)
  }

  /// Delivers the open questions, and the messages that need an acknowledgement and are younger
  /// than `reAlertResumeLimit`, one by one, and returns the rest. Their age does not matter and neither
  /// does what else came in with them: a summary or silence would drop exactly what the user
  /// asked to be pestered about.
  private func deliverMustAcknowledge(_ messages: [NtfyMessage]) async -> [NtfyMessage] {
    let config = await currentConfig()
    let now = clock.now()
    var rest: [NtfyMessage] = []
    for message in messages {
      let urgent =
        DeliveryPolicy.requiresAcknowledge(message, config: config)
        && now.timeIntervalSince(message.time) < Self.reAlertResumeLimit
      if urgent || message.isQuestion {
        deliver(message)
      } else {
        rest.append(message)
      }
    }
    return rest
  }

  private static func digest(_ messages: [NtfyMessage]) -> MissedMessageDecision {
    guard let oldest = messages.min(by: { $0.time < $1.time }) else { return .silent }
    return .summary(count: messages.count, oldestTopic: oldest.topic)
  }

  func isPending(_ ref: MessageRef) -> Bool {
    inFlight?.ref == ref || queue.contains { $0.ref == ref }
  }

  /// An update replaces the notification it updates: older queued items of the sequence go, a
  /// post in flight is not followed up, and the earlier notification's timers stop.
  private func dropSuperseded(by message: NtfyMessage) {
    let identifier = message.notificationIdentifier
    queue.removeAll { $0.identifier == identifier }
    unstoredMessages.removeAll {
      $0.notificationIdentifier == identifier && $0.ref != message.ref
    }
    if inFlight?.identifier == identifier, inFlight?.fate == .keep { inFlight?.fate = .superseded }
    timers.cancel(identifier: identifier)
  }

  /// The config delivery acts on: the file, or the last one that loaded while it is broken.
  public func currentConfig() async -> Config {
    do throws(NtfyError) {
      let config = try await configStore.loadChecked()
      lastGoodConfig = config
      return config
    } catch {
      log("config not loaded, using the last good one or defaults: \(error)")
      return lastGoodConfig ?? Config()
    }
  }

  func markNotified(_ ref: MessageRef) async {
    settled.insert(ref)
    do throws(NtfyError) {
      try await history.markNotified(topic: ref.topic, id: ref.id, at: clock.now())
    } catch {
      log("message \(ref.topic)/\(ref.id) not marked notified: \(error)")
    }
  }
}

extension Duration {
  var timeInterval: TimeInterval {
    let parts = components
    return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
  }
}
