import Foundation
import NtfyCore

/// What a topic notifies about, as the Topics table offers it. It is one choice over two stored
/// values, `mute` and `minPriority`.
public enum TopicNotify: Sendable, Hashable, CaseIterable {
  case everything, from2, from3, from4, from5, nothing

  /// The lowest priority that notifies; nil without a filter.
  public var minPriority: Int? {
    switch self {
    case .everything, .nothing: nil
    case .from2: 2
    case .from3: 3
    case .from4: 4
    case .from5: 5
    }
  }

  public var title: String {
    switch self {
    case .everything: "Everything"
    case .nothing: "Nothing"
    case .from2, .from3, .from4, .from5: "Priority \(minPriority ?? 0) and up"
    }
  }

  /// A stored minimum of 1 filters nothing, so it reads as everything.
  public init(_ settings: TopicSettings) {
    if settings.mute {
      self = .nothing
    } else {
      self = Self.allCases.first { $0.minPriority == settings.minPriority } ?? .everything
    }
  }
}

/// One line of the Topics section.
public struct TopicRow: Sendable, Hashable, Identifiable {
  public enum Origin: Sendable, Hashable {
    /// Subscribed on the server; read only here.
    case server
    /// Added locally (`subscribe`); can be removed again.
    case local
    /// Known only from the history or from topic settings.
    case seen
  }

  public let name: String
  public let origin: Origin
  /// Also in the local additions, whatever else it is.
  public let isLocal: Bool
  public let settings: TopicSettings

  public var id: String { name }
}

extension SettingsModel {
  /// Server topics in server order, then local additions, then every other topic seen in the
  /// history or in the topic settings, by name.
  public var topicRows: [TopicRow] {
    var rows: [TopicRow] = []
    var seen: Set<String> = []
    func add(_ name: String, _ origin: TopicRow.Origin) {
      guard seen.insert(name).inserted else { return }
      rows.append(
        TopicRow(
          name: name, origin: origin, isLocal: config.extraTopics.contains(name),
          settings: config.topicSettings[name] ?? TopicSettings()))
    }
    for name in serverTopics { add(name, .server) }
    for name in config.extraTopics { add(name, .local) }
    for name in (historyTopics + config.topicSettings.keys).sorted() { add(name, .seen) }
    return rows
  }

  /// Mirrors `ntfy-mac subscribe <topic>`: adds a local topic unless it is already one.
  @discardableResult
  public func subscribe(_ topic: String) async -> Bool {
    let name = topic.trimmingCharacters(in: .whitespacesAndNewlines)
    guard TopicResolver.isValid(name) else {
      refuse("Invalid topic name \u{201C}\(name)\u{201D}: use 1-64 letters, digits, - or _.")
      return false
    }
    guard !config.extraTopics.contains(name) else {
      refuse("Topic \u{201C}\(name)\u{201D} is already subscribed.")
      return false
    }
    await write { if !$0.extraTopics.contains(name) { $0.extraTopics.append(name) } }
    return true
  }

  /// Subscribes to the typed topic and clears the field when it worked.
  public func addTypedTopic() async {
    if await subscribe(newTopicText) { newTopicText = "" }
  }

  /// Mirrors `ntfy-mac unsubscribe <topic>`: only local additions can go; the server's own
  /// subscriptions are managed in the ntfy web app.
  @discardableResult
  public func unsubscribe(_ topic: String) async -> Bool {
    guard config.extraTopics.contains(topic) else {
      refuse(
        "Topic \u{201C}\(topic)\u{201D} is not a local addition. "
          + "Server subscriptions are managed in the ntfy web app.")
      return false
    }
    await write { $0.extraTopics.removeAll { $0 == topic } }
    return true
  }

  /// The table's one choice, in one write. Nothing mutes and keeps the filter for later; every
  /// other choice unmutes and sets the filter.
  public func setNotify(_ choice: TopicNotify, topic: String) async {
    await updateTopic(topic) {
      $0.mute = choice == .nothing
      if choice != .nothing { $0.minPriority = choice.minPriority }
    }
  }

  public func setMute(_ mute: Bool, topic: String) async {
    await updateTopic(topic) { $0.mute = mute }
  }

  /// `nil` removes the filter.
  public func setMinPriority(_ priority: Int?, topic: String) async {
    let pinned = priority.map { Priority(clamping: $0).rawValue }
    await updateTopic(topic) { $0.minPriority = pinned }
  }

  /// Blank or `nil` removes the emoji.
  public func setEmoji(_ emoji: String?, topic: String) async {
    let normalized = TopicSettings.normalizedEmoji(emoji)
    await updateTopic(topic) { $0.emoji = normalized }
  }

  /// Keeps a topic's messages out of "All messages", its unread count and the menu bar.
  public func setHideFromAll(_ hide: Bool, topic: String) async {
    await updateTopic(topic) { $0.hideFromAll = hide }
  }

  private func updateTopic(
    _ topic: String, _ change: @escaping @Sendable (inout TopicSettings) -> Void
  ) async {
    await write { $0.updateTopic(topic, change) }
  }
}
