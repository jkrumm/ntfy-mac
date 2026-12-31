import Foundation

/// The digest of what was missed since a moment: what is open, what recovered and how much else
/// came. These lines are facts from the history. `addingLine` can end them with one marked line a
/// model wrote about the rest; it never changes a fact.
public struct AwayDigest: Sendable, Hashable {
  /// The model's line, or why there is none.
  public enum ExtraLine: Sendable, Hashable {
    /// Too few groups, or no model to ask.
    case notAsked
    case written(String)
    case missing(reason: String)
  }

  public static let title = "While you were away"
  /// With fewer groups in the rest, the facts name them all.
  public static let minGroupsForLine = 3
  /// How long the digest waits for the model.
  public static let lineLimit: Duration = .seconds(20)

  private static let maxListed = 3
  private static let maxRest = 4

  /// The messages of the window that were shown as notifications.
  public let count: Int
  public let glance: Glance
  public private(set) var extraLine = ExtraLine.notAsked
  private let facts: String

  public var text: String {
    guard case .written(let line) = extraLine else { return facts }
    return "\(facts)\n✦ \(line)"
  }

  /// Every message of the groups the text speaks of: open (older ones too), recovered and rest.
  public var messages: [MessageRef] {
    [glance.open, glance.older, glance.recovered, glance.rest].joined().flatMap(\.messages)
      .map { MessageRef(topic: $0.message.topic, id: $0.message.id) }
  }

  public init(count: Int, glance: Glance, calendar: Calendar) {
    self.count = count
    self.glance = glance
    facts = Self.lines(count: count, glance: glance, calendar: calendar).joined(separator: "\n")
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
      "Recovered: \($0.title), down \(OutageDuration.text($0.outageLength))"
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

}

extension AwayDigest {
  /// This digest with a model's line about the rest. `summarizer` is called only with enough
  /// groups to ask about. An error, an answer that `RoutineLine` drops and no answer within
  /// `lineLimit` leave the facts alone. Ends at the limit or on cancellation also when the model
  /// does not react to being cancelled.
  public func addingLine(
    clock: any Clock, from summarizer: @escaping @Sendable () async -> (any MessageSummarizing)?
  ) async -> AwayDigest {
    guard glance.rest.count >= Self.minGroupsForLine else { return self }
    let (answers, answer) = AsyncStream<ExtraLine>.makeStream()
    let asking = Task { [rest = glance.rest] in
      answer.yield(await Self.ask(await summarizer(), about: rest))
      answer.finish()
    }
    let limit = Task {
      guard (try? await clock.sleep(for: Self.lineLimit)) != nil else { return }
      answer.yield(.missing(reason: "no answer in time"))
      answer.finish()
    }
    defer {
      asking.cancel()
      limit.cancel()
    }
    var digest = self
    digest.extraLine = await answers.first { _ in true } ?? .missing(reason: "cancelled")
    return digest
  }

  private static func ask(
    _ summarizer: (any MessageSummarizing)?, about rest: [MessageGroup]
  ) async -> ExtraLine {
    guard let summarizer else { return .notAsked }
    do throws(NtfyError) {
      let answer = try await summarizer.line(rest)
      guard let line = RoutineLine.accepted(answer, about: rest) else {
        return .missing(reason: "the answer did not pass the check")
      }
      return .written(line)
    } catch {
      return .missing(reason: "\(error)")
    }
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

/// How long an outage lasted, as History, the panel and the digest write it: "11 min", "1 h 30 min",
/// "2 d 3 h"; "under 1 min" below that.
public enum OutageDuration {
  public static func text(_ seconds: TimeInterval) -> String {
    let minutes = Int(max(seconds, 0) / 60)
    if minutes < 1 { return "under 1 min" }
    if minutes < 60 { return "\(minutes) min" }
    let (hours, rest) = (minutes / 60, minutes % 60)
    if hours < 24 { return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min" }
    return hours % 24 == 0 ? "\(hours / 24) d" : "\(hours / 24) d \(hours % 24) h"
  }
}
