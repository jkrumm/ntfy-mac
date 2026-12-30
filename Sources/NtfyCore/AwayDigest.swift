import Foundation

/// The digest of what was missed since a moment: what is open, what recovered and how much else
/// came. Every line is a fact from the history; no model is asked.
public struct AwayDigest: Sendable, Hashable {
  public static let title = "While you were away"

  private static let maxListed = 3
  private static let maxRest = 4

  /// The messages of the window that were shown as notifications.
  public let count: Int
  public let glance: Glance
  public let text: String

  public init(count: Int, glance: Glance, calendar: Calendar) {
    self.count = count
    self.glance = glance
    text = Self.lines(count: count, glance: glance, calendar: calendar).joined(separator: "\n")
  }

  /// A part with nothing in it leaves its line, or its share of the first line, out.
  private static func lines(count: Int, glance: Glance, calendar: Calendar) -> [String] {
    var head: [String] = []
    if !glance.open.isEmpty { head.append("\(glance.open.count) open") }
    if !glance.recovered.isEmpty { head.append("\(glance.recovered.count) recovered") }
    let noun = count == 1 ? "message" : "messages"
    head.append("\(count) \(noun) since \(clock(glance.since, calendar))")
    var lines = [head.joined(separator: " · ")]

    lines += glance.open.prefix(maxListed).map {
      "Open: \($0.title) (\($0.topic), \(clock($0.last, calendar)))"
    }
    if glance.open.count > maxListed { lines.append("+\(glance.open.count - maxListed) more") }
    if !glance.older.isEmpty { lines.append("\(glance.older.count) older open") }
    lines += glance.recovered.prefix(maxListed).map {
      "Recovered: \($0.title), down \(length($0.outageLength))"
    }

    let largest = glance.rest.sorted {
      $0.count != $1.count ? $0.count > $1.count : $0.last > $1.last
    }
    var also = largest.prefix(maxRest).map { "\($0.title) \($0.count)" }
    if largest.count > maxRest { also.append("+\(largest.count - maxRest) more") }
    if !also.isEmpty { lines.append("Also: " + also.joined(separator: " · ")) }
    return lines
  }

  private static func clock(_ date: Date, _ calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
  }

  private static func length(_ seconds: TimeInterval) -> String {
    let minutes = Int(seconds) / 60
    if minutes < 1 { return "under 1 min" }
    if minutes < 60 { return "\(minutes) min" }
    let (hours, rest) = (minutes / 60, minutes % 60)
    if hours < 24 { return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min" }
    return hours % 24 == 0 ? "\(hours / 24) d" : "\(hours / 24) d \(hours % 24) h"
  }
}

/// Reads the history and builds the digest of a window.
public struct DigestBuilder: Sendable {
  /// How far before the window the history is read, so a Down from then still pairs with its Up.
  public static let lookback: TimeInterval = 7 * 24 * 60 * 60

  private let inbox: any HistoryInbox

  public init(inbox: any HistoryInbox) {
    self.inbox = inbox
  }

  /// The digest of the window from `since` on. `count` is the messages of the window that were
  /// shown as notifications: notified, and not kept back by their topic's settings (mute, minimum
  /// priority). What is open or recovered is read from the whole history of the topics that
  /// notify.
  ///
  /// `includingQueued` also counts the messages still waiting to be shown; one acknowledged
  /// before it was shown never will be, so it stays out.
  public func digest(
    since: Date, config: Config, now: Date, calendar: Calendar, includingQueued: Bool = false
  ) async throws(NtfyError) -> AwayDigest {
    // Bounded by `now`: what arrives later belongs to the next window.
    let messages = try await Glance.read(
      inbox, from: since.addingTimeInterval(-Self.lookback), until: now)
    let count = messages.filter { row in
      let shown = row.notifiedAt != nil || (includingQueued && !row.isAcknowledged)
      return shown && row.message.time >= since && !config.suppresses(row.message)
    }.count
    return AwayDigest(
      count: count, glance: Glance.make(messages, config: config, since: since, now: now),
      calendar: calendar)
  }
}
