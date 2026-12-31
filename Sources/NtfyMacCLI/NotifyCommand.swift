import ArgumentParser
import Foundation
import NtfyCore
import NtfyIPC

private struct NotifyReport: Encodable {
  let posted: Bool
  let paused: Bool
  /// Written as `null` when the app gave none.
  let id: String?

  private enum CodingKeys: String, CodingKey { case posted, paused, id }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(posted, forKey: .posted)
    try container.encode(paused, forKey: .paused)
    try container.encode(id, forKey: .id)
  }
}

private struct ClearReport: Encodable {
  let id: String
  let cleared = true
}

struct NotifyCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "notify",
    abstract: "Send a local notification through the app (no server needed).",
    discussion: """
      With --json the payload is read from stdin and the result is printed as JSON:
        echo '{"title":"T","body":"B"}' | ntfy-mac notify --json
      --id <key> (or "id" in the JSON) names a notification, and a later one with the same id
      replaces it. The --json result carries the id. --clear <key> marks it read and takes it
      off the screen; the history keeps it. --clear always prints JSON. A key is 1-64 letters,
      digits, - or _.
      """
  )

  @Option(name: .shortAndLong, help: "The notification text.") var message: String?
  @Option(name: .shortAndLong, help: "The title (default: ntfy-mac).") var title: String?
  @Option(name: .shortAndLong, help: "Priority 1-5 (sound and urgency).") var priority: Int?
  @Option(name: .customLong("tag"), help: "An emoji tag name; repeatable.") var tags: [String] = []
  @Option(name: .customLong("url"), help: "Open this URL when the notification is clicked.")
  var url: String?
  @Option(
    name: [.short, .customLong("dismiss-after")],
    help: "Remove the notification after this many seconds (0 keeps it).")
  var dismissAfter: Double?
  @Option(name: .customLong("id"), help: "A key; a later notification with it replaces this one.")
  var key: String?
  @Option(name: .customLong("clear"), help: "Take the notification with this id off the screen.")
  var clear: String?
  @OptionGroup var output: OutputOptions

  func validate() throws {
    let flagged =
      message != nil || title != nil || priority != nil || !tags.isEmpty || url != nil
      || dismissAfter != nil || key != nil
    if let clear {
      guard !flagged, !output.json else {
        throw ValidationError("--clear takes only the id; drop the other options.")
      }
      try validateKey(clear, label: "--clear")
      return
    }
    if output.json {
      guard !flagged else {
        throw ValidationError("--json reads the whole payload from stdin; drop the other options.")
      }
      return
    }
    guard let message, !message.isEmpty else {
      throw ValidationError("-m / --message is required (or --json with a payload on stdin).")
    }
    if let priority { try validatePriority(priority, label: "Priority") }
    if let dismissAfter, !dismissAfter.isFinite || dismissAfter < 0 {
      throw ValidationError("-d / --dismiss-after must be a number of seconds, 0 or more.")
    }
    if let url { try validateClickURL(url) }
    if let key { try validateKey(key, label: "--id") }
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    if let clear { return try await execute(clear: clear, environment, out) }
    let payload = try buildPayload(environment)
    let request = Request(id: UUID().uuidString, command: .notify, notify: payload)
    let response = try await environment.app.send(request, launch: true)
    let result = try response.requireSuccess()?.notify
    let posted = result?.posted ?? true
    if payload.sequenceID != nil, result?.id == nil {
      out.note(
        "The running ntfy-mac app is older and ignored the id: nothing was replaced. "
          + "Update it, then run: ntfy-mac start")
    }
    out.result(
      NotifyReport(posted: posted, paused: !posted, id: result?.id),
      text: posted ? "Notification sent." : "Notifications are paused; this one is held back."
    )
  }

  private func execute(
    clear key: String, _ environment: CLIEnvironment, _ out: Output
  ) async throws {
    let request = Request(
      id: UUID().uuidString, command: .clear, clear: MessageTarget(topic: "local", id: key))
    let response = try await environment.app.send(request, launch: true)
    try response.requireKnownCommand("clear notifications")
    _ = try response.requireSuccess()
    out.record(ClearReport(id: key))
  }

  private func buildPayload(_ environment: CLIEnvironment) throws -> NotifyPayload {
    if output.json {
      guard !environment.terminal.stdinIsTTY else {
        throw CLIFailure.usage(
          "--json reads the payload from stdin, but stdin is a terminal. "
            + "Pipe it: echo '{\"body\":\"hi\"}' | ntfy-mac notify --json")
      }
      return try NotifyInput.payload(json: environment.readStandardInput())
    }
    return NotifyPayload(
      title: title ?? NotifyInput.defaultTitle, body: message ?? "",
      priority: priority ?? Priority.default.rawValue, tags: tags,
      clickURL: try url.map(NotifyInput.clickURL), dismissAfterSeconds: dismissAfter,
      sequenceID: key)
  }
}
