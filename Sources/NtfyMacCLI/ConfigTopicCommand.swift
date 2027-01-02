import ArgumentParser
import NtfyCore
import NtfyPlatform

/// One topic's settings as `config topic` prints them.
struct TopicSettingsRow: Encodable, Sendable {
  let topic: String
  let mute: Bool
  let minPriority: Int?
  let emoji: String?
  let hideFromAll: Bool
  let run: String?
  /// What applies, for the text output; the JSON carries the stored fields.
  private let isHiddenFromAll: Bool

  private enum CodingKeys: String, CodingKey {
    case topic, mute, minPriority, emoji, hideFromAll, run
  }

  init(topic: String, settings: TopicSettings) {
    self.topic = topic
    mute = settings.mute
    minPriority = settings.minPriority
    emoji = settings.emoji
    hideFromAll = settings.hideFromAll
    run = settings.run
    isHiddenFromAll = settings.isHiddenFromAll
  }

  var text: String {
    "\(topic): " + (mute ? "muted" : "notifying")
      + ", minimum priority " + (minPriority.map(String.init) ?? "none")
      + ", emoji " + (emoji ?? "none")
      + (isHiddenFromAll ? ", hidden from All messages" : "")
      + (run.map { ", runs \($0)" } ?? "")
  }
}

struct TopicList: Encodable, Sendable {
  let topics: [TopicSettingsRow]

  init(_ config: Config) {
    topics = config.topicSettings.keys.sorted().map {
      TopicSettingsRow(topic: $0, settings: config.topicSettings[$0] ?? TopicSettings())
    }
  }

  var text: String {
    topics.isEmpty
      ? "No topic has its own settings. Set one with: ntfy-mac config topic set <topic> --mute"
      : topics.map(\.text).joined(separator: "\n")
  }
}

struct ConfigTopicCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "topic", abstract: "Show and change the settings of one topic.",
    discussion: """
      The topic follows the verb: ntfy-mac config topic show|set|reset <topic>. `config topic
      list` shows every topic with settings of its own. A muted topic is stored in the history,
      never notified and hidden from All messages; a minimum priority holds back messages below
      it; a topic hidden from All messages still notifies (unless muted). A hidden topic keeps its
      own view, but its messages stay out of All messages, the unread count and the menu bar.
      """,
    subcommands: [
      ConfigTopicList.self, ConfigTopicShow.self, ConfigTopicSet.self, ConfigTopicReset.self,
    ])

  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    try await ConfigTopicList.list(environment, out)
  }
}

struct ConfigTopicList: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "list", abstract: "List the topics that have settings of their own.")

  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    try await Self.list(environment, out)
  }

  static func list(_ environment: CLIEnvironment, _ out: Output) async throws {
    let list = TopicList(try await environment.config.loadChecked())
    out.result(list, text: list.text)
  }
}

struct ConfigTopicShow: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "show", abstract: "Show the settings of a topic.")

  @Argument(help: "The topic.") var topic: String
  @OptionGroup var output: OutputOptions

  func validate() throws { try validateTopic(topic) }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let config = try await environment.config.loadChecked()
    let row = TopicSettingsRow(
      topic: topic, settings: config.topicSettings[topic] ?? TopicSettings())
    out.result(row, text: row.text)
  }
}

struct ConfigTopicSet: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "set",
    abstract:
      "Mute, filter, hide or give an emoji to a topic, or run a script for its messages.",
    discussion: """
      At least one option is required. --min-priority takes 1 to 5, or none to remove the filter;
      --emoji takes an emoji for the notification title, or none to remove it. --hide-from-all
      keeps the topic's messages out of All messages, the unread count and the menu bar;
      --show-in-all undoes it. A muted topic is left out the same way until --unmute.

      --run takes the absolute path of an executable file, or none to remove it. The app starts it,
      without arguments, once for each new message of the topic, with the message as JSON on stdin
      and in NTFY_ variables. Whoever may publish to the topic decides what it reads. The file must
      be yours and writable by nobody else, and the server must be read with a token.

        ntfy-mac config topic set builds --mute
        ntfy-mac config topic set builds --min-priority 4 --emoji 🔨
        ntfy-mac config topic set updates --hide-from-all
        ntfy-mac config topic set builds --run ~/bin/on-build
      """)

  @Argument(help: "The topic.") var topic: String
  @Flag(name: .long, help: "Store messages without notifying, out of All messages.") var mute =
    false
  @Flag(name: .long, help: "Notify again.") var unmute = false
  @Option(name: .long, help: "Hold back messages below this priority (1-5), or none.")
  var minPriority: String?
  @Option(name: .long, help: "Prefix for the notification title, or none.") var emoji: String?
  @Flag(name: .long, help: "Keep the topic's messages out of All messages and the unread count.")
  var hideFromAll = false
  @Flag(name: .long, help: "Undo --hide-from-all; a muted topic stays hidden.") var showInAll =
    false
  @Option(name: .long, help: "Executable to start for each new message, or none.")
  var run: String?
  @OptionGroup var output: OutputOptions

  func validate() throws {
    try validateTopic(topic)
    guard !(mute && unmute) else {
      throw ValidationError("Use either --mute or --unmute, not both.")
    }
    guard !(hideFromAll && showInAll) else {
      throw ValidationError("Use either --hide-from-all or --show-in-all, not both.")
    }
    guard
      mute || unmute || minPriority != nil || emoji != nil || hideFromAll || showInAll
        || run != nil
    else {
      throw ValidationError(
        "Nothing to set: pass --mute, --unmute, --min-priority, --emoji, --hide-from-all, "
          + "--show-in-all or --run.")
    }
    _ = try parsedMinPriority()
    _ = try parsedEmoji()
  }

  /// `.some(nil)` is `none`; `nil` leaves the value alone.
  private func parsedMinPriority() throws -> Int?? {
    guard let minPriority else { return nil }
    if minPriority == "none" { return .some(nil) }
    guard let value = Int(minPriority), Priority.range.contains(value) else {
      throw ValidationError("--min-priority must be 1-5 or none (got \(minPriority)).")
    }
    return .some(value)
  }

  private func parsedEmoji() throws -> String?? {
    guard let emoji else { return nil }
    let trimmed = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == "none" { return .some(nil) }
    guard !trimmed.isEmpty else { throw ValidationError("--emoji must not be empty (use none).") }
    return .some(trimmed)
  }

  /// Nil leaves the script alone; both values nil removes it. A path is checked before it is
  /// saved, as it is again before each run.
  private func parsedScript(_ environment: CLIEnvironment) async throws -> (
    path: String?, origin: String?
  )? {
    guard let run else { return nil }
    if run == "none" { return (nil, nil) }
    let settings = try await environment.settings(adopting: false)
    let origin = ServerOrigin.key(for: settings.url)
    let refusal =
      ScriptPolicy.serverRefusal(
        chosenOn: origin, server: settings.url, hasToken: settings.token != nil)
      ?? ScriptPolicy.fileRefusal(run, runner: PosixScriptRunner())
    if let refusal { throw CLIFailure.runtime("script-refused", "Not set: \(refusal)") }
    return (run, origin)
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let minPriority = try parsedMinPriority()
    let emoji = try parsedEmoji()
    let topic = topic
    let mute = mute
    let unmute = unmute
    let hideFromAll = hideFromAll
    let showInAll = showInAll
    let script = try await parsedScript(environment)
    try await environment.config.update { config in
      config.updateTopic(topic) { settings in
        if mute { settings.mute = true }
        if unmute { settings.mute = false }
        if let minPriority { settings.minPriority = minPriority }
        if let emoji { settings.emoji = emoji }
        if hideFromAll { settings.hideFromAll = true }
        if showInAll { settings.hideFromAll = false }
        if let script {
          settings.run = script.path
          settings.runOrigin = script.origin
        }
      }
    }
    let config = try await environment.config.load()
    let row = TopicSettingsRow(
      topic: topic, settings: config.topicSettings[topic] ?? TopicSettings())
    out.result(row, text: row.text)
  }
}

struct ConfigTopicReset: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "reset", abstract: "Remove every setting of a topic.")

  @Argument(help: "The topic.") var topic: String
  @OptionGroup var output: OutputOptions

  func validate() throws { try validateTopic(topic) }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let topic = topic
    try await environment.config.update { $0.topicSettings[topic] = nil }
    let row = TopicSettingsRow(topic: topic, settings: TopicSettings())
    out.result(row, text: row.text)
  }
}
