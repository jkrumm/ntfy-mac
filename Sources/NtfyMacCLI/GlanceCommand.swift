import ArgumentParser
import Foundation
import NtfyCore
import NtfyPlatform

struct GlanceCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "glance", abstract: "Show what is open, what recovered and what else arrived.",
    discussion: """
      Reads the history database directly; the app need not run and is never started. Repeats of
      one message are one group. Without --since it starts at the last look at the menu or the
      History window, else 24 hours back. Open is what waits: a monitor that is still down, or a message of
      priority 4 or 5 that is not acknowledged. Open groups with nothing in the last 24 hours are
      only counted, as older. Messages held back by a topic's settings are left out. With --json
      every key is always present; a group carries the ids of its messages and the first line of
      the newest one, not whole bodies.
      """)

  static let defaultSince = Glance.recent

  @Option(
    name: .long,
    help: """
      Look back a duration (30m, 2h, 1d) or to an ISO 8601 time. \
      Default: the last look, else 24 hours.
      """)
  var since: String?
  @OptionGroup var output: OutputOptions

  func validate() throws {
    guard let since, TimePoint.parse(since, now: Date()) == nil else { return }
    throw ValidationError(
      "--since must be a duration like 30m, 2h, 1d or an ISO 8601 time (got \(since)).")
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    // The topic settings decide what counts, so the file must be readable even with NTFY_URL.
    let config = try await environment.config.loadChecked()
    let now = environment.clock.now()
    let start =
      since.flatMap { TimePoint.parse($0, now: now) }
      ?? lastLook(environment, out)
      ?? now.addingTimeInterval(-Self.defaultSince)
    let gap = Self.gap(since: start, environment, out)
    let glance =
      if let inbox = try await environment.openHistory() {
        try await Glance.load(inbox, config: config, since: start, now: now, gap: gap)
      } else {
        Glance.make([], config: config, since: start, now: now, gap: gap)
      }
    out.result(GlanceReport(glance), text: GlanceReport.text(glance))
  }

  private static func healthRecord(_ environment: CLIEnvironment) -> FileHealthStore {
    FileHealthStore(
      url: FileHealthStore.defaultURL(applicationSupport: environment.paths.applicationSupport))
  }

  /// The app's last gap, when it ended after `start`. A record that cannot be read costs the gap,
  /// not the glance.
  private static func gap(
    since start: Date, _ environment: CLIEnvironment, _ out: Output
  ) -> DateInterval? {
    do throws(NtfyError) {
      guard let gap = try healthRecord(environment).peek()?.lastGap, gap.to > start,
        gap.from <= gap.to
      else { return nil }
      return DateInterval(start: gap.from, end: gap.to)
    } catch {
      out.note("health record not read, so no gap is shown: \(error)")
      return nil
    }
  }

  /// An unreadable record is said, and the default stands in for it.
  private func lastLook(_ environment: CLIEnvironment, _ out: Output) -> Date? {
    do throws(NtfyError) {
      return try Self.healthRecord(environment).peek()?.lastLook
    } catch {
      out.note("Could not read the last look, using 24 hours: \(error.cliMessage)")
      return nil
    }
  }
}

/// What `glance --json` prints. Every key is always present; unknown values are `null`.
struct GlanceReport: Encodable {
  struct Action: Encodable {
    let label: String
    let kind: String
  }

  struct Gap: Encodable {
    let start: Date
    let end: Date
  }

  struct Group: Encodable {
    let key: String
    let topic: String
    let title: String
    let line: String
    let count: Int
    let priority: Int
    let first: Date
    let last: Date
    let state: String
    /// Message ids, newest first.
    let messages: [String]
    let actions: [Action]

    init(_ group: MessageGroup) {
      key = group.key
      topic = group.topic
      title = group.title
      line = group.line
      count = group.count
      priority = group.priority.rawValue
      first = group.first
      last = group.last
      state = group.state.rawValue
      messages = group.messages.map(\.message.id)
      actions = group.actions.map { Action(label: $0.label, kind: $0.kind.name) }
    }
  }

  let verdict: String
  let asOf: Date
  let since: Date
  let open: [Group]
  let older: Int
  let recovered: [Group]
  let rest: [Group]
  let gap: Gap?
  let newCount: Int

  private enum CodingKeys: String, CodingKey {
    case verdict, asOf, since, open, older, recovered, rest, gap, newCount
  }

  init(_ glance: Glance) {
    verdict = glance.verdict
    asOf = glance.asOf
    since = glance.since
    open = glance.open.map(Group.init)
    older = glance.older.count
    recovered = glance.recovered.map(Group.init)
    rest = glance.rest.map(Group.init)
    gap = glance.gap.map { Gap(start: $0.start, end: $0.end) }
    newCount = glance.newCount
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(verdict, forKey: .verdict)
    try container.encode(asOf, forKey: .asOf)
    try container.encode(since, forKey: .since)
    try container.encode(open, forKey: .open)
    try container.encode(older, forKey: .older)
    try container.encode(recovered, forKey: .recovered)
    try container.encode(rest, forKey: .rest)
    try container.encode(gap, forKey: .gap)
    try container.encode(newCount, forKey: .newCount)
  }

  static func text(_ glance: Glance) -> String {
    var lines = [glance.verdict]
    if !glance.older.isEmpty {
      lines.append("\(glance.older.count) older still open, nothing in the last 24 hours")
    }
    let sections = [
      ("Open", glance.open), ("Recovered", glance.recovered), ("Also arrived", glance.rest),
    ]
    for (name, groups) in sections where !groups.isEmpty {
      lines += ["", name] + groups.map(row)
    }
    return lines.joined(separator: "\n")
  }

  private static func row(_ group: MessageGroup) -> String {
    let times = group.count > 1 ? " (\(group.count)x)" : ""
    let line = group.line.isEmpty ? "" : ": \(MessageText.shortened(group.line))"
    return "  \(MessageText.timestamp(group.last))  \(group.topic)  p\(group.priority.rawValue)  "
      + "\(group.title)\(times)\(line)"
  }
}
