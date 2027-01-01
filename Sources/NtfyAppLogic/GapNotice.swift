import Foundation
import NtfyCore

/// Says once from when to when the app received nothing. It is handed the gap when the connection
/// that ended it is up. The away digest may take the sentence as its first line within `wait`;
/// otherwise it is posted on its own, without a sound.
///
/// Like the away digest it keeps to a pause, quiet hours and meetings (`DigestHold`): then nothing
/// is posted, and the health record alone keeps the gap.
public actor GapNotice {
  public static let wait: Duration = .seconds(60)
  public static let title = "ntfy-mac was off"
  /// A server keeps messages for a limited time, 12 hours by default.
  private static let cacheSpan: TimeInterval = 12 * 60 * 60

  private let poster: any NotificationPoster
  private let config: any ConfigStore
  private let meeting: any MeetingStateProviding
  private let clock: any NtfyCore.Clock
  private let calendar: Calendar
  private let log: @Sendable (String) -> Void
  private var pending: HealthGap?
  private var countdown: Task<Void, Never>?

  public init(
    poster: any NotificationPoster, config: any ConfigStore, meeting: any MeetingStateProviding,
    clock: any NtfyCore.Clock, calendar: Calendar = .autoupdatingCurrent,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.poster = poster
    self.config = config
    self.meeting = meeting
    self.clock = clock
    self.calendar = calendar
    self.log = log
  }

  /// A gap has ended. A newer one replaces one that still waits.
  public func note(_ gap: HealthGap) {
    pending = gap
    countdown?.cancel()
    countdown = Task { [clock] in
      do { try await clock.sleep(for: Self.wait) } catch { return }
      await self.announce()
    }
  }

  /// The gap that waits, handed out once: no notification of its own follows unless it is handed
  /// back with `restore`.
  public func take() -> HealthGap? {
    guard let gap = pending else { return nil }
    pending = nil
    countdown?.cancel()
    countdown = nil
    return gap
  }

  /// Hands back a gap that `take` gave out and no digest posted. It counts down again, unless a
  /// newer gap waits meanwhile.
  public func restore(_ gap: HealthGap) {
    guard pending == nil else { return }
    note(gap)
  }

  public func stop() {
    countdown?.cancel()
    countdown = nil
    pending = nil
  }

  private func announce() async {
    let held = await isHeld()
    // Taken while the hold was read: the digest says it, or a newer gap counts down.
    guard !Task.isCancelled, let gap = pending else { return }
    pending = nil
    guard !held else { return log("gap notice held back by a pause, quiet hours or a meeting") }
    do throws(NtfyError) {
      try await poster.postNotice(
        title: Self.title, body: Self.sentence(gap, calendar: calendar))
    } catch {
      log("gap notice not posted: \(error)")
    }
  }

  /// A config that cannot be read holds the notice back: a pause could be in it.
  private func isHeld() async -> Bool {
    let stored: Config
    do throws(NtfyError) {
      stored = try await config.loadChecked()
    } catch {
      log("config not read: \(error)")
      return true
    }
    return DigestHold.holds(
      stored, meeting: await meeting.current(), meetingKnown: await meeting.hasReading(),
      now: clock.now(), calendar: calendar)
  }

  // MARK: Text

  /// The notification's text, also the first line of a digest.
  public static func sentence(_ gap: HealthGap, calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "EEE d MMM HH:mm"
    var text =
      "ntfy-mac was not receiving for \(hours(gap)), from \(formatter.string(from: gap.from)) "
      + "to \(formatter.string(from: gap.to)). \(caughtUp(gap))"
    if gap.to.timeIntervalSince(gap.from) > cacheSpan {
      text += " Older ones may be gone from the server."
    }
    return text
  }

  /// The short text for the menu bar panel.
  public static func panelText(_ gap: HealthGap) -> String {
    "Off for \(hours(gap)). \(caughtUp(gap))"
  }

  private static func hours(_ gap: HealthGap) -> String {
    let count = Int(gap.to.timeIntervalSince(gap.from) / 3600)
    return "\(count) \(count == 1 ? "hour" : "hours")"
  }

  private static func caughtUp(_ gap: HealthGap) -> String {
    "\(gap.caughtUp) \(gap.caughtUp == 1 ? "message" : "messages") caught up."
  }
}
