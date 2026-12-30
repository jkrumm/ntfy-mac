import ArgumentParser
import Foundation
import NtfyCore
import NtfyIPC

struct WaitCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "wait", abstract: "Block until a matching message arrives.",
    discussion: """
      For scripts and agents waiting on a human. Starts the app if needed. Only messages sent
      after the command started count; with --after <id>, only messages sent no earlier than
      that message of the topic, itself excluded, even if they arrived before the command
      started. --match is a case-insensitive substring of title or message, or /regex/
      (/regex/i ignores case). Exit 0 prints the message; no match within --timeout seconds
      exits 1 with the error code timeout. A topic the app does not follow exits 1 with
      not-subscribed; an --after id that never shows up, with not-found. --ack acknowledges
      the match through the app after it is printed.
      """)

  static let defaultTimeout = 300.0
  /// How long to ask an app that is still connecting which topics it follows.
  static let topicsTimeout = 10.0

  @Option(name: .long, help: "The topic to watch.") var topic: String
  @Option(name: .long, help: "A substring, or /regex/, to find in the title or message.")
  var match: String
  @Option(name: .long, help: "Give up after this many seconds (default 300).")
  var timeout: Double = Self.defaultTimeout
  @Option(name: .long, help: "Only messages with at least this priority (1-5).")
  var minPriority: Int?
  @Option(name: .long, help: "Count replies to this message id, also ones already there.")
  var after: String?
  @Flag(name: .long, help: "Acknowledge the matching message.") var ack = false
  @OptionGroup var output: OutputOptions

  func validate() throws {
    try validateTopic(topic)
    _ = try MessageMatcher(match)
    if let minPriority { try validatePriority(minPriority, label: "--min-priority") }
    guard timeout.isFinite, timeout > 0 else {
      throw ValidationError("--timeout must be a number of seconds above 0 (got \(timeout)).")
    }
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let matcher = try MessageMatcher(match)
    let start = environment.clock.now()
    let deadline = start.addingTimeInterval(timeout)
    let feed = environment.historyFeed()
    let filter = HistoryQuery(
      topic: topic, minPriority: minPriority.flatMap(Priority.init(rawValue:)))
    var follower = HistoryFollower(
      feed: feed, filter: filter, clock: environment.clock, start: start)
    // Before the app is asked: what it stores from here on, while it starts too, is new.
    if after == nil { _ = try await follower.poll() }
    try await requireFollowedTopic(
      environment, out, until: min(deadline, start.addingTimeInterval(Self.topicsTimeout)))
    // Server times are whole seconds.
    var earliest = Date(timeIntervalSince1970: start.timeIntervalSince1970.rounded(.down))
    if let after {
      earliest = try await time(of: after, in: feed, clock: environment.clock, until: deadline)
      follower = HistoryFollower(
        feed: feed, filter: filter, clock: environment.clock, start: earliest)
    }
    guard
      let found = try await follower.firstMatch(
        until: deadline,
        where: { [earliest, after] entry in
          entry.message.time >= earliest && entry.message.id != after
            && matcher.matches(entry.message)
        })
    else {
      throw CLIFailure.runtime(
        "timeout", "No message on \(topic) matched \"\(match)\" within \(Int(timeout.rounded())) s."
      )
    }
    out.result(MessageView(found), text: MessageText.full(found))
    if ack { _ = try await AckCommand.acknowledge(topic: topic, id: found.message.id, environment) }
  }

  /// Starts the app when it is down and fails for a topic it does not follow. An app that cannot
  /// tell by `limit`, or is too old to, gets a note instead.
  private func requireFollowedTopic(
    _ environment: CLIEnvironment, _ out: Output, until limit: Date
  ) async throws {
    while true {
      let request = Request(id: UUID().uuidString, command: .status)
      let response = try await environment.app.send(request, launch: true)
      let status = try response.requireSuccess()?.status
      let remaining = limit.timeIntervalSince(environment.clock.now())
      if let topics = status?.topics {
        if topics.contains(topic) { return }
        // A topic the config already names, just subscribed: the app is still taking it over.
        let added = try await environment.config.load().extraTopics.contains(topic)
        guard added, remaining > 0 else {
          throw CLIFailure.runtime(
            "not-subscribed",
            "The app does not follow \(topic). Run: ntfy-mac subscribe \(topic)")
        }
      } else if status?.connection == "connected" || remaining <= 0 {
        break
      }
      let nap = min(HistoryFollower.defaultInterval, .seconds(remaining))
      try await environment.clock.sleep(for: nap)
    }
    out.note("cannot check that the app follows \(topic)")
  }

  /// When the message `--after` names was sent, waiting for the app to store it.
  private func time(
    of id: String, in feed: HistoryFeed, clock: any NtfyCore.Clock, until deadline: Date
  ) async throws -> Date {
    while true {
      if let entry = try await feed.inbox()?.message(topic: topic, id: id) {
        return entry.message.time
      }
      let remaining = deadline.timeIntervalSince(clock.now())
      guard remaining > 0 else {
        throw CLIFailure.runtime("not-found", "No message \(topic)/\(id) in the history.")
      }
      try await clock.sleep(for: min(HistoryFollower.defaultInterval, .seconds(remaining)))
    }
  }
}
