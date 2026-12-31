import Foundation

/// Decides when the user is back and a digest of what they missed is due. Pure: it is told what
/// happened and when, and answers with the moment to summarize from.
///
/// - Leaving is a lock, a display sleep or a system sleep; the first one starts the absence.
/// - Returning is the displays coming back or an unlock (`didWake` alone can be a dark wake). A
///   digest is due when the absence lasted at least `minAwayMinutes`.
/// - Opening the History window or the menu bar is a check: a digest is due when the last check is
///   at least `minAwayMinutes` old, and the open counts as a check either way.
/// - The last check also moves when a digest was posted (`markChecked`), so the next digest
///   starts where the last one stopped. Nothing is persisted: it starts at launch.
public struct ReturnPolicy: Sendable {
  private var awaySince: Date?
  private var lastCheck: Date

  public init(now: Date) {
    lastCheck = now
  }

  /// The start of the window to summarize when this event ends a long enough absence, else nil.
  public mutating func handle(
    _ event: SystemEvent, now: Date, settings: SummarySettings
  ) -> Date? {
    switch event {
    case .willSleep, .screensDidSleep, .screenLocked:
      awaySince = awaySince ?? now
      return nil
    case .screensDidWake, .screenUnlocked:
      guard let left = awaySince else { return nil }
      awaySince = nil
      guard settings.enabled, now.timeIntervalSince(left) >= minimum(settings) else {
        return nil
      }
      return lastCheck
    case .didWake, .pathChanged, .clockChanged:
      return nil
    }
  }

  /// The History window or the menu bar was opened.
  public mutating func windowOpened(now: Date, settings: SummarySettings) -> Date? {
    let previous = lastCheck
    lastCheck = now
    guard settings.enabled, now.timeIntervalSince(previous) >= minimum(settings) else {
      return nil
    }
    return previous
  }

  /// A digest was posted.
  public mutating func markChecked(at now: Date) {
    lastCheck = now
  }

  private func minimum(_ settings: SummarySettings) -> TimeInterval {
    TimeInterval(settings.minAwayMinutes * 60)
  }
}

/// Builds the summarizer of an endpoint, or nothing without a key. Only the endpoint test asks for
/// one: the digest itself makes no network request.
public struct SummarizerProvider: Sendable {
  public typealias Make =
    @Sendable (
      _ endpoint: String, _ key: String, _ model: String, _ allowInsecure: Bool
    ) -> (any MessageSummarizing)?

  private let keys: any SecretStore
  private let make: Make

  public init(keys: any SecretStore, make: @escaping Make) {
    self.keys = keys
    self.make = make
  }

  /// Asks `make` with the given values and the stored key.
  public func summarizer(
    endpoint: String, model: String, allowInsecure: Bool
  ) async -> (any MessageSummarizing)? {
    guard let key = try? await keys.token(), !key.isEmpty else { return nil }
    return make(endpoint, key, model, allowInsecure)
  }
}

/// Whether the user's own hold on notifications covers the digest or a question: a manual pause,
/// quiet hours or a meeting. The digest is a notification, so it keeps to them; it waits for the
/// next return and the window it would have covered rolls over. Priority 5 gets no bypass: a digest
/// has no single priority.
public enum DigestHold: Sendable, Hashable {
  /// `until` is nil when only the user ends it.
  case paused(until: Date?)
  case quietHours(until: Date)
  /// `until` is nil when the meeting's own end decides.
  case meeting(MeetingReason, until: Date?)
  /// Meetings hold notifications back and nobody has looked yet whether one is going on.
  case meetingUnknown

  public static func holds(
    _ config: Config, meeting: MeetingState, meetingKnown: Bool, now: Date, calendar: Calendar
  ) -> Bool {
    current(config, meeting: meeting, meetingKnown: meetingKnown, now: now, calendar: calendar)
      != nil
  }

  /// The hold that covers `now`, nil when nothing does.
  public static func current(
    _ config: Config, meeting: MeetingState, meetingKnown: Bool, now: Date, calendar: Calendar
  ) -> DigestHold? {
    if let until = config.pausedUntil, until > now {
      return .paused(until: PauseWindow.isIndefinite(until) ? nil : until)
    }
    if config.quietHours.contains(now, calendar: calendar) {
      return .quietHours(until: config.quietHours.nextEnd(after: now, calendar: calendar))
    }
    if let reason = config.meeting.effectiveState(detected: meeting, at: now).reason {
      let end = reason == .presenting ? config.meeting.presentingUntil : nil
      return .meeting(reason, until: end.flatMap { PauseWindow.isIndefinite($0) ? nil : $0 })
    }
    return config.meeting.mode == .pause && !meetingKnown ? .meetingUnknown : nil
  }

  /// What holds notifications back and until when, as one sentence.
  public var summary: String {
    switch self {
    case .paused(let until?): "Notifications are paused until \(until.formatted(.iso8601))."
    case .paused(nil): "Notifications are paused until you resume them."
    case .quietHours(let until): "Quiet hours last until \(until.formatted(.iso8601))."
    case .meeting(.presenting, let until?):
      "You are presenting until \(until.formatted(.iso8601))."
    case .meeting(.presenting, nil): "You are presenting until you turn it off."
    case .meeting(let reason, _): "A meeting is on (\(reason.summary)) until it ends."
    case .meetingUnknown: "Whether a meeting is on is not known yet; try again in a few seconds."
    }
  }
}
