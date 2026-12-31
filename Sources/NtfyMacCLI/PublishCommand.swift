import ArgumentParser
import Foundation
import NtfyCore

struct PublishCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "publish", abstract: "Publish a message to a topic on the ntfy server.",
    discussion: """
      Sends the message with the configured token (never over plain http unless allowInsecure is
      set). -m - reads the message from stdin. Prints the id and time the server assigned.
        echo "build done" | ntfy-mac publish builds -m - -t CI -p 4 --tag white_check_mark
      --id <key> names the notification: a later publish with the same id replaces it, and
      publish <topic> --clear <key> marks it read and dismisses it on every device. A key is
      1-64 letters, digits, - or _.
      """)

  @Argument(help: "The topic to publish to.") var topic: String
  @Option(name: .shortAndLong, help: "The message text, or - to read stdin.") var message: String?
  @Option(name: .shortAndLong, help: "The title.") var title: String?
  @Option(name: .shortAndLong, help: "Priority 1-5.") var priority: Int?
  @Option(name: .customLong("tag"), help: "An emoji tag name; repeatable.") var tags: [String] = []
  @Option(name: .long, help: "Open this URL when the notification is clicked.") var click: String?
  @Option(name: .customLong("id"), help: "A key; a later message with it replaces this one.")
  var key: String?
  @Option(name: .customLong("clear"), help: "Dismiss the notification with this id everywhere.")
  var clear: String?
  @OptionGroup var output: OutputOptions

  private struct Report: Encodable {
    let id: String
    let topic: String
    let time: Date
  }

  private struct ClearReport: Encodable {
    let id: String
    let topic: String
    let cleared = true
  }

  func validate() throws {
    try validateTopic(topic)
    if let clear {
      guard message == nil, title == nil, priority == nil, tags.isEmpty, self.click == nil,
        key == nil
      else { throw ValidationError("--clear takes only the topic and the id.") }
      try validateKey(clear, label: "--clear")
      return
    }
    guard let message, !message.isEmpty else {
      throw ValidationError("-m / --message is required (or --clear <id>).")
    }
    if let key { try validateKey(key, label: "--id") }
    if let priority { try validatePriority(priority, label: "Priority") }
    if let click { try validateClickURL(click) }
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    if let clear { return try await execute(clear: clear, environment, out) }
    let text = try body(environment)
    let publisher = try await publisher(environment)
    let sent = try await publisher.publish(
      PublishRequest(
        topic: topic, message: text, title: title,
        priority: priority.flatMap(Priority.init(rawValue:)),
        tags: tags, click: try click.map(NotifyInput.clickURL), sequenceID: key))
    out.result(
      Report(id: sent.id, topic: sent.topic, time: sent.time),
      text: "Published \(sent.topic)/\(sent.id).")
  }

  private func execute(
    clear key: String, _ environment: CLIEnvironment, _ out: Output
  ) async throws {
    let publisher = try await publisher(environment)
    try await publisher.clear(topic: topic, key: key)
    out.result(ClearReport(id: key, topic: topic), text: key)
  }

  private func publisher(_ environment: CLIEnvironment) async throws -> any NtfyPublishing {
    let settings = try await environment.settings()
    return environment.publisher(
      settings.url, try settings.requiredToken(), settings.allowInsecure)
  }

  private func body(_ environment: CLIEnvironment) throws -> String {
    guard message == "-" else { return message ?? "" }
    guard !environment.terminal.stdinIsTTY else {
      throw CLIFailure.usage("-m - reads the message from stdin, but stdin is a terminal.")
    }
    var text = String(bytes: environment.readStandardInput(), encoding: .utf8) ?? ""
    while text.hasSuffix("\n") || text.hasSuffix("\r") { text.removeLast() }
    guard !text.isEmpty else { throw CLIFailure.usage("The message on stdin is empty.") }
    return text
  }
}
