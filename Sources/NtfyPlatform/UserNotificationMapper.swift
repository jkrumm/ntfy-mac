import Foundation
import NtfyCore
import UserNotifications

/// The pure translation between our values and UserNotifications objects.
public enum UserNotificationMapper {
  /// The only keys in `userInfo`: the response handler looks everything else up in the history.
  public static let topicKey = "topic"
  public static let idKey = "id"
  /// The digest's messages: a JSON array of [topic, id]. Not under `topicKey` and `idKey`, which
  /// would make a click on the digest one on a message.
  public static let digestKey = "digest"
  /// The identifier prefix of the missed-message summary, which has no `userInfo`.
  public static let summaryPrefix = "summary/"
  static let categoryPrefix = "ntfy:"
  static let attachmentIdentifier = "image"

  // MARK: Content to spec

  /// - Parameter timeSensitiveAllowed: Without the time-sensitive entitlement the system does
  ///   not honour the level, so it degrades to `.active` here.
  public static func spec(
    for content: NotificationContent, attachment: URL?, timeSensitiveAllowed: Bool = true
  ) -> UserNotificationSpec {
    let interruption =
      content.interruption == .timeSensitive && !timeSensitiveAllowed
      ? InterruptionLevel.active : content.interruption
    let category = content.buttons.isEmpty ? nil : category(for: content)
    return UserNotificationSpec(
      identifier: content.identifier, title: content.title, subtitle: content.subtitle,
      body: content.body, threadID: content.threadID, sound: content.sound,
      interruption: interruption, relevance: content.relevance,
      userInfo: userInfo(for: content.messageRef), category: category, attachment: attachment)
  }

  public static func summarySpec(
    count: Int, oldestTopic: String, cause: MissedSummaryCause = .away, identifier: String
  ) -> UserNotificationSpec {
    let body =
      switch cause {
      case .away: "\(count) notifications while you were away (\(oldestTopic))"
      case .meeting:
        "\(count) \(count == 1 ? "message" : "messages") while you were in a meeting"
      }
    return UserNotificationSpec(
      identifier: identifier, title: "ntfy-mac", subtitle: "Open ntfy to review",
      body: body, threadID: nil,
      sound: "Pop", interruption: .active, relevance: 0.5, userInfo: [:], category: nil,
      attachment: nil)
  }

  /// The digest of missed messages. Its identifier carries the summary prefix, so a click opens the
  /// History window like the missed-message summary's does, on `messages` when it names some.
  public static func digestSpec(
    title: String, body: String, messages: [MessageRef], identifier: String
  ) -> UserNotificationSpec {
    UserNotificationSpec(
      identifier: identifier, title: title, subtitle: "", body: body, threadID: nil,
      sound: "Pop", interruption: .active, relevance: 0.5,
      userInfo: userInfo(forDigest: messages), category: nil, attachment: nil)
  }

  /// A note about the app itself: no sound, no banner. Its identifier carries the summary prefix.
  public static func noticeSpec(title: String, body: String, identifier: String)
    -> UserNotificationSpec
  {
    UserNotificationSpec(
      identifier: identifier, title: title, subtitle: "", body: body, threadID: nil,
      sound: nil, interruption: .passive, relevance: 0.5, userInfo: [:], category: nil,
      attachment: nil)
  }

  /// One category per notification, because the buttons differ per message.
  public static func category(for content: NotificationContent) -> NotificationCategorySpec {
    NotificationCategorySpec(
      identifier: categoryPrefix + content.identifier,
      actions: content.buttons.map { NotificationActionSpec(id: $0.id, title: $0.title) })
  }

  /// The notification identifier a category of ours belongs to.
  static func notificationIdentifier(ofCategory identifier: String) -> String? {
    identifier.hasPrefix(categoryPrefix) ? String(identifier.dropFirst(categoryPrefix.count)) : nil
  }

  static func userInfo(for ref: MessageRef) -> [String: String] {
    [topicKey: ref.topic, idKey: ref.id]
  }

  /// `nil` unless both keys are present as strings.
  public static func messageRef(from userInfo: [AnyHashable: Any]) -> MessageRef? {
    guard let topic = userInfo[topicKey] as? String, let id = userInfo[idKey] as? String,
      !topic.isEmpty, !id.isEmpty
    else { return nil }
    return MessageRef(topic: topic, id: id)
  }

  /// Empty without messages, so a click is then one on a summary.
  static func userInfo(forDigest messages: [MessageRef]) -> [String: String] {
    guard !messages.isEmpty,
      // swiftlint:disable:next silent_write - an array of strings always encodes
      let data = try? JSONEncoder().encode(messages.map { [$0.topic, $0.id] }),
      let text = String(bytes: data, encoding: .utf8)
    else { return [:] }
    return [digestKey: text]
  }

  /// `nil` without the digest's key, or when what it holds is no list of messages.
  public static func digestMessages(from userInfo: [AnyHashable: Any]) -> [MessageRef]? {
    guard let text = userInfo[digestKey] as? String,
      let pairs = try? JSONDecoder().decode([[String]].self, from: Data(text.utf8)),
      !pairs.isEmpty, pairs.allSatisfy({ $0.count == 2 })
    else { return nil }
    return pairs.map { MessageRef(topic: $0[0], id: $0[1]) }
  }

  // MARK: Spec to UserNotifications

  public static func content(from spec: UserNotificationSpec) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = spec.title
    content.subtitle = spec.subtitle
    content.body = spec.body
    if let thread = spec.threadID { content.threadIdentifier = thread }
    if let sound = spec.sound {
      content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: sound))
    }
    content.interruptionLevel = level(spec.interruption)
    content.relevanceScore = spec.relevance
    content.userInfo = spec.userInfo
    if let category = spec.category { content.categoryIdentifier = category.identifier }
    if let file = spec.attachment,
      let attachment = try? UNNotificationAttachment(
        identifier: attachmentIdentifier, url: file, options: nil)
    {
      content.attachments = [attachment]
    }
    return content
  }

  public static func category(from spec: NotificationCategorySpec) -> UNNotificationCategory {
    let actions = spec.actions.map {
      UNNotificationAction(identifier: $0.id, title: $0.title, options: [])
    }
    return UNNotificationCategory(
      identifier: spec.identifier, actions: actions, intentIdentifiers: [], options: [])
  }

  static func level(_ level: InterruptionLevel) -> UNNotificationInterruptionLevel {
    switch level {
    case .passive: .passive
    case .active: .active
    case .timeSensitive: .timeSensitive
    }
  }

  // MARK: Errors

  /// A refusal by the system is a permission problem; everything else is reported as `.storage`.
  public static func error(from error: any Error) -> NtfyError {
    if let error = error as? NtfyError { return error }
    if (error as? UNError)?.code == .notificationsNotAllowed { return .permissionDenied }
    return .storage("notification center: \(error.localizedDescription)")
  }
}
