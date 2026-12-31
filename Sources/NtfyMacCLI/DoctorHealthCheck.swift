import Foundation
import NtfyCore

/// Judges the app's own health record: was it off, did messages come late, what did it cost.
/// These checks warn and never fail.
extension DoctorChecks {
  private static let quitGap: TimeInterval = 10 * 60
  /// A run without an end was last seen up to an hour before it stopped.
  private static let unknownGap: TimeInterval = 70 * 60
  private static let lateShare = 0.01
  private static let footprintLimit: UInt64 = 200_000_000
  private static let cpuSecondsPerHour = 15.0

  func healthChecks(appIsDown: Bool) -> [DoctorCheck] {
    let names = ["uptime", "delay", "cost"]
    switch HealthReadout(file: environment.paths.healthFile) {
    case .none:
      return names.map { DoctorCheck($0, .skipped, "Skipped (no health record yet)") }
    case .unreadable(let error):
      return names.map {
        DoctorCheck($0, .warn, "Health record unreadable", detail: error.cliMessage)
      }
    case .found(let record):
      let now = environment.clock.now()
      let week = HealthWeek(record, now: now)
      return [
        uptimeCheck(record.runs, appIsDown: appIsDown, now: now),
        delayCheck(week),
        costCheck(week),
      ]
    }
  }

  private struct Gap {
    let start: Date
    let end: Date
    let isOpen: Bool

    var length: TimeInterval { end.timeIntervalSince(start) }

    var text: String {
      let minutes = Int(length / 60)
      let duration = minutes < 120 ? "\(minutes) min" : "\(minutes / 60) h"
      let stop = MessageText.timestamp(end)
      let still = isOpen ? "still off at " : ""
      return "\(duration), \(MessageText.timestamp(start)) to \(still)\(stop)"
    }
  }

  /// The time after `run`, when it is longer than a restart explains.
  private func gap(after run: HealthRun, until: Date, isOpen: Bool) -> Gap? {
    let ended = run.how == .unknown ? nil : run.end
    let gap = Gap(start: ended ?? run.lastAlive, end: until, isOpen: isOpen)
    return gap.length > (ended == nil ? Self.unknownGap : Self.quitGap) ? gap : nil
  }

  private func uptimeCheck(_ runs: [HealthRun], appIsDown: Bool, now: Date) -> DoctorCheck {
    let since = now.addingTimeInterval(-Double(HealthWeek.dayCount) * 86_400)
    var gaps = zip(runs, runs.dropFirst()).compactMap { run, next in
      next.start >= since ? gap(after: run, until: next.start, isOpen: false) : nil
    }
    if appIsDown, let last = runs.last, let open = gap(after: last, until: now, isOpen: true) {
      gaps.append(open)
    }
    guard let longest = gaps.max(by: { $0.length < $1.length }) else {
      return DoctorCheck("uptime", .passed, "No long gap in 7 days")
    }
    let others = gaps.count - 1
    return DoctorCheck(
      "uptime", .warn, "The app was off for \(longest.text)",
      detail: others > 0 ? "\(others) more gap(s) in 7 days" : nil)
  }

  private func delayCheck(_ week: HealthWeek) -> DoctorCheck {
    guard week.received > 0 else {
      return DoctorCheck("delay", .passed, "No messages in 7 days")
    }
    let message =
      "\(week.lateAwake) of \(week.received) message(s) in 7 days came over "
      + "\(Int(HealthRecorder.lateAfter)) s late with the Mac awake"
    guard Double(week.lateAwake) > Double(week.received) * Self.lateShare else {
      return DoctorCheck("delay", .passed, message)
    }
    return DoctorCheck(
      "delay", .warn, message, detail: "Longest delay: \(week.longestDelaySeconds) s")
  }

  /// Processor time is judged from one connected hour on: before that, the start outweighs it.
  private func costCheck(_ week: HealthWeek) -> DoctorCheck {
    let hours = week.connectedMinutes / 60
    let rate = hours >= 1 ? week.cpuSeconds / hours : nil
    var message = "Peak memory \(week.footprintMaxBytes / 1_000_000) MB"
    if let rate { message += ", \(String(format: "%.1f", rate)) CPU s per connected hour" }
    message += " (7 days)"
    let over =
      week.footprintMaxBytes > Self.footprintLimit || (rate ?? 0) > Self.cpuSecondsPerHour
    guard over else { return DoctorCheck("cost", .passed, message) }
    return DoctorCheck(
      "cost", .warn, message,
      detail: "Expected at most 200 MB and 15 CPU s per connected hour")
  }
}
