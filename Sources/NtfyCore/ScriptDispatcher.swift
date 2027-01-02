import Foundation

/// Starts the script of a topic once for each newly stored message: one at a time per topic, with
/// a limited queue and start rate, and a time limit per run. Mute, quiet hours and pause do not
/// apply. `enqueue` never waits for a script.
public actor ScriptDispatcher {
  /// Messages older than this when stored start nothing.
  public static let maximumAge: TimeInterval = 5 * 60
  public static let maximumWaiting = 20
  public static let startsPerMinute = 10
  public static let timeLimit: Duration = .seconds(60)

  private let server: URL
  private let hasToken: Bool
  private let config: any ConfigStore
  private let runner: any ScriptRunning
  private let failures: any ScriptFailureRecording
  private let clock: any Clock
  private let log: @Sendable (String) -> Void

  private var waiting: [String: [NtfyMessage]] = [:]
  private var workers: [String: Task<Void, Never>] = [:]
  private var starts: [String: [Date]] = [:]
  private var stopped = false

  public init(
    server: URL, hasToken: Bool, config: any ConfigStore, runner: any ScriptRunning,
    failures: any ScriptFailureRecording, clock: any Clock,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.server = server
    self.hasToken = hasToken
    self.config = config
    self.runner = runner
    self.failures = failures
    self.clock = clock
    self.log = log
  }

  /// Takes the messages the history has just stored for the first time.
  public func enqueue(_ messages: [NtfyMessage]) async {
    guard let settings = await topicSettings(), !stopped else { return }
    let oldest = clock.now().addingTimeInterval(-Self.maximumAge)
    for message in messages {
      let topic = message.topic
      guard settings[topic]?.run != nil, message.time >= oldest else { continue }
      guard waiting[topic, default: []].count < Self.maximumWaiting else {
        fail(topic, "more than \(Self.maximumWaiting) messages waiting; one was skipped")
        continue
      }
      waiting[topic, default: []].append(message)
      if workers[topic] == nil { workers[topic] = Task { await self.work(topic) } }
    }
  }

  /// Returns once nothing waits or runs.
  public func idle() async {
    while let worker = workers.values.first { await worker.value }
  }

  /// Drops what waits and ends what runs.
  public func stop() async {
    stopped = true
    waiting = [:]
    for worker in workers.values { worker.cancel() }
    await idle()
  }

  private func work(_ topic: String) async {
    while !Task.isCancelled, let message = waiting[topic]?.first {
      waiting[topic]?.removeFirst()
      await start(message)
    }
    workers[topic] = nil
  }

  private func start(_ message: NtfyMessage) async {
    let topic = message.topic
    guard let settings = await topicSettings()?[topic], let path = settings.run else { return }
    let refusal =
      ScriptPolicy.serverRefusal(
        chosenOn: settings.runOrigin, server: server, hasToken: hasToken)
      ?? ScriptPolicy.fileRefusal(path, runner: runner)
    if let refusal { return fail(topic, refusal) }

    let now = clock.now()
    var recent = starts[topic, default: []].filter { now.timeIntervalSince($0) < 60 }
    guard recent.count < Self.startsPerMinute else {
      return fail(topic, "more than \(Self.startsPerMinute) starts in a minute; one was skipped")
    }
    recent.append(now)
    starts[topic] = recent

    let input: Data
    do {
      input = try Self.json(message)
    } catch {
      return fail(topic, "cannot encode the message")
    }
    let ended = await Self.limited(
      runner: runner, clock: clock, path: path, input: input,
      variables: Self.variables(message))
    // Ended by `stop`, not by the script.
    guard !Task.isCancelled else { return }
    switch ended {
    case .exited(0): break
    case .exited(let status): fail(topic, "the script exited with status \(status)")
    case .failed(let reason): fail(topic, reason)
    case .timedOut:
      fail(topic, "the script was ended after \(Self.timeLimit.components.seconds) seconds")
    }
  }

  /// Nil when the config cannot be read; nothing runs then.
  private func topicSettings() async -> [String: TopicSettings]? {
    do throws(NtfyError) {
      return try await config.load().topicSettings
    } catch {
      log("no script runs, the config cannot be read: \(error)")
      return nil
    }
  }

  private enum Ended: Sendable {
    case exited(Int32)
    case failed(String)
    case timedOut
  }

  private static func limited(
    runner: any ScriptRunning, clock: any Clock, path: String, input: Data,
    variables: [String: String]
  ) async -> Ended {
    await withTaskGroup(of: Ended?.self) { group -> Ended in
      group.addTask {
        do throws(NtfyError) {
          return .exited(try await runner.run(path: path, input: input, variables: variables))
        } catch {
          return .failed("cannot start the script: \(error)")
        }
      }
      group.addTask {
        do {
          try await clock.sleep(for: timeLimit)
        } catch {
          return nil
        }
        return .timedOut
      }
      var first: Ended?
      while first == nil, let next = await group.next() { first = next }
      group.cancelAll()
      return first ?? .failed("the run was cancelled")
    }
  }

  private func fail(_ topic: String, _ reason: String) {
    log("script of topic \(topic): \(reason)")
    do throws(NtfyError) {
      try failures.record(ScriptFailure(time: clock.now(), topic: topic, reason: reason))
    } catch {
      log("script failure not recorded: \(error)")
    }
  }

  /// The object `ls --json` prints for a message that is neither read nor acknowledged.
  private static func json(_ message: NtfyMessage) throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(MessageView(StoredMessage(message: message)))
  }

  /// The message as environment variables. A NUL would cut a value short, so it is removed.
  private static func variables(_ message: NtfyMessage) -> [String: String] {
    [
      "NTFY_ID": message.id,
      "NTFY_TOPIC": message.topic,
      "NTFY_TITLE": message.title ?? "",
      "NTFY_MESSAGE": message.body,
      "NTFY_PRIORITY": String(message.priority.rawValue),
      "NTFY_TAGS": message.tags.joined(separator: ","),
      "NTFY_TIME": message.time.formatted(Date.ISO8601FormatStyle()),
      "NTFY_CLICK": message.click?.absoluteString ?? "",
    ].mapValues { $0.replacingOccurrences(of: "\0", with: "") }
  }
}
