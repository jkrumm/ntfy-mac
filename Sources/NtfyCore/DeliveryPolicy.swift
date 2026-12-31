import Foundation

/// The single pure step from a stored message to what the user is shown.
public enum DeliveryPolicy {
  /// macOS shows at most this many buttons.
  public static let maxButtons = 3

  public static func content(for message: NtfyMessage, config: Config) -> NotificationContent {
    let profile = PriorityProfile(priority: message.priority.rawValue, config: config)
    let requiresAcknowledge = requiresAcknowledge(message, config: config)
    let emojis = TagEmoji.render(message.tags)
    let ref = MessageRef(topic: message.topic, id: message.id)
    return NotificationContent(
      identifier: message.notificationIdentifier,
      threadID: message.topic,
      title: title(for: message, config: config),
      subtitle: emojis.isEmpty ? message.topic : "\(message.topic) • \(emojis)",
      body: message.body,
      sound: profile.sound,
      interruption: profile.interruption,
      relevance: profile.relevance,
      dismissAfter: message.isQuestion ? nil : profile.dismissAfter,
      clickURL: message.click.flatMap(URLPolicy.openable),
      imageURL: imageURL(for: message),
      buttons: buttons(for: message, config: config, requiresAcknowledge: requiresAcknowledge),
      requiresAcknowledge: requiresAcknowledge,
      messageRef: ref)
  }

  /// Whether the message repeats until the user acknowledges it. A question does not: only its
  /// options or its end take it away.
  static func requiresAcknowledge(_ message: NtfyMessage, config: Config) -> Bool {
    config.reAlert && message.priority.rawValue >= config.reAlertMinPriority
      && !message.isQuestion
  }

  /// The title, prefixed with the topic's emoji when the topic has one.
  private static func title(for message: NtfyMessage, config: Config) -> String {
    let title = message.title ?? capitalized(message.topic)
    guard let emoji = config.topicSettings[message.topic]?.emoji, !emoji.isEmpty else {
      return title
    }
    return "\(emoji) \(title)"
  }

  private static func capitalized(_ text: String) -> String {
    guard let first = text.first else { return text }
    return first.uppercased() + text.dropFirst()
  }

  /// An image attachment wins over the icon; a URL that fails the policy is skipped.
  private static func imageURL(for message: NtfyMessage) -> URL? {
    let attachment = message.attachment.flatMap { $0.isImage ? $0.url : nil }
    return [attachment, message.icon].compactMap { $0 }.lazy.compactMap(URLPolicy.imageURL).first
  }

  private static func buttons(
    for message: NtfyMessage, config: Config, requiresAcknowledge: Bool
  ) -> [NotificationButton] {
    var result: [NotificationButton] = []
    if requiresAcknowledge {
      result.append(
        NotificationButton(id: "acknowledge", title: "Acknowledge", action: .acknowledge))
    }
    let sent = senderButtons(of: message, config: config, taken: Set(result.map(\.id)))
    result += sent.prefix(maxButtons - result.count)
    return result
  }

  /// The buttons of the sender's actions that a Mac can show, in order and uncapped: what a banner
  /// and a row of the menu bar panel pick from.
  public static func senderButtons(
    of message: NtfyMessage, config: Config, taken: Set<String> = []
  ) -> [NotificationButton] {
    var usedIDs = taken
    return message.actions.enumerated().compactMap { index, action in
      button(for: action, at: index, config: config, usedIDs: &usedIDs)
    }
  }

  private static func button(
    for action: MessageAction, at index: Int, config: Config, usedIDs: inout Set<String>
  ) -> NotificationButton? {
    if action.kind == .answer {
      return NotificationButton(
        id: uniqueID(for: action, usedIDs: &usedIDs), title: action.label, action: .answer,
        actionIndex: index)
    }
    let decision = ActionPolicy.evaluate(action, config: config)
    if case .deny = decision { return nil }
    if action.kind == .copy, let value = action.value {
      return NotificationButton(
        id: uniqueID(for: action, usedIDs: &usedIDs), title: action.label, action: .copy(value),
        actionIndex: index)
    }
    guard let url = action.url else { return nil }
    let id = uniqueID(for: action, usedIDs: &usedIDs)
    guard action.kind == .http else {
      return NotificationButton(
        id: id, title: action.label, action: .openURL(url), actionIndex: index)
    }
    var confirmation: String?
    if case .confirm(let reason) = decision { confirmation = reason }
    guard let call = HTTPCall(action) else { return nil }
    return NotificationButton(
      id: id, title: action.label, action: .http(call, confirmation: confirmation),
      actionIndex: index)
  }

  /// `kind-label` with whitespace folded to `-`, then `-1`, `-2`... on collisions (the 1.x scheme).
  private static func uniqueID(for action: MessageAction, usedIDs: inout Set<String>) -> String {
    let label = action.label.lowercased().replacing(/\s+/, with: "-")
    let base = "\(action.kind.name)-\(label)"
    var id = base
    var suffix = 1
    while usedIDs.contains(id) {
      id = "\(base)-\(suffix)"
      suffix += 1
    }
    usedIDs.insert(id)
    return id
  }
}

extension NtfyMessage {
  /// Stable per notification, so an update of a sequence replaces the notification it updates.
  var notificationIdentifier: String { "\(topic)/\(sequenceID ?? id)" }
}
