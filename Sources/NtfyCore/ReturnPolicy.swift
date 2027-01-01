import Foundation

/// Decides when the user is back from an absence long enough for a digest. Pure: it is told what
/// happened and when.
///
/// - Leaving is a lock, a display sleep or a system sleep; the first one starts the absence.
/// - Returning is an unlock. An absence without a lock also ends when the displays come back; with
///   one it does not, since a display can light up in an empty room. `didWake` alone can be a dark
///   wake.
/// - Opening the History window or the menu bar is never due. It only ends an absence whose unlock
///   was missed.
public struct ReturnPolicy: Sendable {
  /// The start of the absence that runs, nil while the user is there.
  public private(set) var awaySince: Date?
  private var locked = false
  /// The absence a window open ended, and when.
  private var closedByWindow: (left: Date, at: Date)?

  /// A window that stayed open becomes key again as the Mac is unlocked, which can be heard before
  /// the unlock itself. A return this soon after it still counts for the absence it ended.
  private static let windowLead: TimeInterval = 10

  public init() {}

  /// The start of the absence this event ends, when it lasted at least `minAwayMinutes`, else nil.
  public mutating func handle(
    _ event: SystemEvent, now: Date, settings: SummarySettings
  ) -> Date? {
    switch event {
    case .willSleep, .screensDidSleep:
      awaySince = awaySince ?? now
      return nil
    case .screenLocked:
      awaySince = awaySince ?? now
      locked = true
      return nil
    case .screensDidWake:
      if locked { return nil }
      return end(now: now, settings: settings)
    case .screenUnlocked:
      reopen(now: now)
      return end(now: now, settings: settings)
    case .didWake, .pathChanged, .clockChanged:
      return nil
    }
  }

  /// The History window or the menu bar was opened.
  public mutating func windowOpened(now: Date) {
    if let left = awaySince { closedByWindow = (left, now) }
    awaySince = nil
    locked = false
  }

  /// Whether the absence that runs has lasted long enough for a digest.
  public func isLongAbsence(now: Date, settings: SummarySettings) -> Bool {
    guard settings.enabled, let left = awaySince else { return false }
    return now.timeIntervalSince(left) >= TimeInterval(settings.minAwayMinutes * 60)
  }

  private mutating func end(now: Date, settings: SummarySettings) -> Date? {
    let left = awaySince
    let due = isLongAbsence(now: now, settings: settings)
    awaySince = nil
    locked = false
    return due ? left : nil
  }

  private mutating func reopen(now: Date) {
    defer { closedByWindow = nil }
    guard awaySince == nil, let closed = closedByWindow,
      now.timeIntervalSince(closed.at) <= Self.windowLead
    else { return }
    awaySince = closed.left
  }
}

/// Chooses who writes the digest's extra line, and builds the summarizer of an endpoint for its
/// test.
public struct SummarizerProvider: Sendable {
  public typealias Make =
    @Sendable (
      _ provider: SummaryProvider, _ endpoint: String, _ key: String?, _ model: String,
      _ allowInsecure: Bool
    ) -> (any MessageSummarizing)?
  /// The model of this Mac, nil when it cannot be asked now.
  public typealias Device = @Sendable () -> (any MessageSummarizing)?

  private let keys: any SecretStore
  private let make: Make
  private let device: Device

  public init(keys: any SecretStore, make: @escaping Make, device: @escaping Device) {
    self.keys = keys
    self.make = make
    self.device = device
  }

  /// Who writes the extra line under `summary.engine`; nil means the facts alone.
  /// `keyUnreadable` hears why a stored key was not used; the key then counts as none.
  public func summarizer(
    for config: Config, keyUnreadable: @Sendable (NtfyError) -> Void = { _ in }
  ) async -> (any MessageSummarizing)? {
    switch config.summary.engine {
    case .auto: await endpoint(of: config, keyUnreadable: keyUnreadable) ?? device()
    case .device: device()
    case .endpoint: await endpoint(of: config, keyUnreadable: keyUnreadable)
    case .counts: nil
    }
  }

  private func endpoint(
    of config: Config, keyUnreadable: @Sendable (NtfyError) -> Void
  ) async -> (any MessageSummarizing)? {
    await summarizer(
      for: config.summary, allowInsecure: config.allowInsecure, keyUnreadable: keyUnreadable)
  }

  /// Asks `make` with the settings' endpoint and the stored key; nil without an endpoint, or when
  /// the provider needs a key and none is stored for that origin.
  public func summarizer(
    for settings: SummarySettings, allowInsecure: Bool,
    keyUnreadable: @Sendable (NtfyError) -> Void = { _ in }
  ) async -> (any MessageSummarizing)? {
    guard let endpoint = settings.endpoint else { return nil }
    let provider = settings.provider
    let key =
      provider.takesKey ? await key(for: endpoint, unreadable: keyUnreadable) : nil
    guard key != nil || !provider.needsKey else { return nil }
    return make(provider, endpoint, key, settings.model, allowInsecure)
  }

  /// The stored key, when it may go to `endpoint`. A key that cannot be read counts as none.
  private func key(
    for endpoint: String, unreadable: @Sendable (NtfyError) -> Void
  ) async -> String? {
    let stored: SummaryKey?
    do throws(NtfyError) {
      stored = try await keys.summaryKey()
    } catch {
      unreadable(error)
      return nil
    }
    guard let saved = stored, saved.belongs(to: endpoint) else { return nil }
    // A key from before it named an endpoint stays with the first one it is used for.
    if saved.endpoint == nil, !keys.isRunOnly {
      try? await keys.setSummaryKey(saved.key, for: endpoint)
    }
    return saved.key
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
