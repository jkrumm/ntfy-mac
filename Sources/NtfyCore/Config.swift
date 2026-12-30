import Foundation

/// What a per-priority sound setting says. A priority without an entry uses the default sound.
public enum ConfigSound: Sendable, Hashable {
  /// Play no sound (`null` in the file).
  case silent
  case named(String)
}

/// The persisted shape of `~/.config/ntfy-mac/config.json`, exactly as stored: nothing is
/// validated or merged with the environment here (see `ConfigResolver`).
///
/// Keys this version does not know live in `extras` and are written back untouched, as 1.x did
/// when it merged fields into the existing file. A known key whose value has the wrong JSON type
/// is read as absent and is gone after the next write.
public struct Config: Sendable, Hashable {
  public var url: String?
  /// The 1.x plaintext token. The Keychain holds it from 2.0 on; `ConfigTokenMigration` scrubs it.
  public var token: String?
  /// Per-priority (1...5) sound overrides.
  public var sounds: [Int: ConfigSound]
  /// Per-priority (1...5) auto-dismiss seconds; 0 means never.
  public var dismiss: [Int: Double]
  public var extraTopics: [String]
  /// Lets the token travel over plain http to a non-loopback server (a 1.x setup). Off by default.
  public var allowInsecure: Bool
  /// Reads public topics without an account. A written choice, never a guess from a missing token;
  /// a token always wins over it.
  public var anonymous: Bool
  /// Lets `http` message actions reach private-network targets without a confirmation. Off by default.
  public var allowPrivateNetworkActions: Bool
  /// Re-alert urgent messages until they are acknowledged.
  public var reAlert: Bool
  public var reAlertIntervalSeconds: Int
  /// Messages with at least this priority (1...5) require acknowledgement.
  public var reAlertMinPriority: Int
  public var reAlertMaxRepeats: Int
  /// Notifications are held back until this moment (ISO 8601 in the file); absent means not paused.
  public var pausedUntil: Date?
  /// Per-topic mute, minimum priority, emoji and "hide from All messages", keyed by topic name.
  public var topicSettings: [String: TopicSettings]
  public var quietHours: QuietHours
  /// Automatic suppression while a video meeting is detected, and the manual override.
  public var meeting: MeetingSettings
  /// The optional digest of messages missed while away.
  public var summary: SummarySettings
  /// Every other top-level key, preserved verbatim.
  public var extras: [String: ConfigValue]

  public init(
    url: String? = nil,
    token: String? = nil,
    sounds: [Int: ConfigSound] = [:],
    dismiss: [Int: Double] = [:],
    extraTopics: [String] = [],
    allowInsecure: Bool = false,
    anonymous: Bool = false,
    allowPrivateNetworkActions: Bool = false,
    reAlert: Bool = Defaults.reAlert,
    reAlertIntervalSeconds: Int = Defaults.reAlertIntervalSeconds,
    reAlertMinPriority: Int = Defaults.reAlertMinPriority,
    reAlertMaxRepeats: Int = Defaults.reAlertMaxRepeats,
    pausedUntil: Date? = nil,
    topicSettings: [String: TopicSettings] = [:],
    quietHours: QuietHours = QuietHours(),
    meeting: MeetingSettings = MeetingSettings(),
    summary: SummarySettings = SummarySettings(),
    extras: [String: ConfigValue] = [:]
  ) {
    self.url = url
    self.token = token
    self.sounds = sounds
    self.dismiss = dismiss
    self.extraTopics = extraTopics
    self.allowInsecure = allowInsecure
    self.anonymous = anonymous
    self.allowPrivateNetworkActions = allowPrivateNetworkActions
    self.reAlert = reAlert
    self.reAlertIntervalSeconds = reAlertIntervalSeconds
    self.reAlertMinPriority = Priority(clamping: reAlertMinPriority).rawValue
    self.reAlertMaxRepeats = reAlertMaxRepeats
    self.pausedUntil = pausedUntil
    self.topicSettings = topicSettings
    self.quietHours = quietHours
    self.meeting = meeting
    self.summary = summary
    self.extras = extras
  }

  /// Values used when a key is absent; the file only stores what differs.
  public enum Defaults {
    public static let reAlert = true
    public static let reAlertIntervalSeconds = 300
    public static let reAlertMinPriority = 5
    public static let reAlertMaxRepeats = 12
  }

  private enum Key {
    static let url = "url"
    static let token = "token"
    static let sounds = "sounds"
    static let dismiss = "dismiss"
    static let extraTopics = "extraTopics"
    static let allowInsecure = "allowInsecure"
    static let anonymous = "anonymous"
    static let allowPrivateNetworkActions = "allowPrivateNetworkActions"
    static let reAlert = "reAlert"
    static let reAlertIntervalSeconds = "reAlertIntervalSeconds"
    static let reAlertMinPriority = "reAlertMinPriority"
    static let reAlertMaxRepeats = "reAlertMaxRepeats"
    static let pausedUntil = "pausedUntil"
    static let topicSettings = "topicSettings"
    static let quietHours = "quietHours"
    static let meeting = "meeting"
    static let summary = "summary"
    static let known: Set<String> = [
      url, token, sounds, dismiss, extraTopics, allowInsecure, anonymous,
      allowPrivateNetworkActions, reAlert, reAlertIntervalSeconds, reAlertMinPriority,
      reAlertMaxRepeats, pausedUntil, topicSettings, quietHours, meeting, summary,
    ]
  }

  /// Every top-level key this version reads. The settings catalog must cover them (`token` aside).
  public static var knownKeys: Set<String> { Key.known }

  private static let priorities = 1...5

  /// Builds a config from a decoded JSON object.
  public init(object: [String: ConfigValue]) {
    url = object[Key.url]?.stringValue
    token = object[Key.token]?.stringValue
    sounds = [:]
    for (key, value) in object[Key.sounds]?.objectValue ?? [:] {
      guard let priority = Int(key), Self.priorities.contains(priority) else { continue }
      if case .null = value {
        sounds[priority] = .silent
      } else if let name = value.stringValue {
        sounds[priority] = .named(name)
      }
    }
    dismiss = [:]
    for (key, value) in object[Key.dismiss]?.objectValue ?? [:] {
      guard let priority = Int(key), Self.priorities.contains(priority) else { continue }
      if let seconds = value.numberValue { dismiss[priority] = seconds }
    }
    extraTopics = (object[Key.extraTopics]?.arrayValue ?? []).compactMap(\.stringValue)
    allowInsecure = object[Key.allowInsecure]?.isTrue ?? false
    anonymous = object[Key.anonymous]?.isTrue ?? false
    allowPrivateNetworkActions = object[Key.allowPrivateNetworkActions]?.isTrue ?? false
    if case .bool(let enabled)? = object[Key.reAlert] {
      reAlert = enabled
    } else {
      reAlert = Defaults.reAlert
    }
    reAlertIntervalSeconds =
      object[Key.reAlertIntervalSeconds]?.intValue.flatMap { $0 > 0 ? $0 : nil }
      ?? Defaults.reAlertIntervalSeconds
    reAlertMinPriority =
      object[Key.reAlertMinPriority]?.intValue.map { Priority(clamping: $0).rawValue }
      ?? Defaults.reAlertMinPriority
    reAlertMaxRepeats =
      object[Key.reAlertMaxRepeats]?.intValue.flatMap { $0 >= 0 ? $0 : nil }
      ?? Defaults.reAlertMaxRepeats
    pausedUntil = object[Key.pausedUntil]?.stringValue.flatMap(Self.parseDate)
    topicSettings = (object[Key.topicSettings]?.objectValue ?? [:]).compactMapValues {
      TopicSettings(value: $0)
    }
    quietHours = QuietHours(value: object[Key.quietHours])
    meeting = MeetingSettings(value: object[Key.meeting])
    summary = SummarySettings(value: object[Key.summary])
    extras = object.filter { !Self.Key.known.contains($0.key) }
  }

  /// The JSON object to write: extras plus every field that has a value.
  public var object: [String: ConfigValue] {
    var result = extras
    if let url { result[Key.url] = .string(url) }
    if let token { result[Key.token] = .string(token) }
    if !sounds.isEmpty {
      result[Key.sounds] = .object(
        Dictionary(
          uniqueKeysWithValues: sounds.map { priority, sound in
            switch sound {
            case .silent: (String(priority), ConfigValue.null)
            case .named(let name): (String(priority), ConfigValue.string(name))
            }
          }))
    }
    if !dismiss.isEmpty {
      result[Key.dismiss] = .object(
        Dictionary(uniqueKeysWithValues: dismiss.map { (String($0.key), .number($0.value)) }))
    }
    if !extraTopics.isEmpty { result[Key.extraTopics] = .array(extraTopics.map { .string($0) }) }
    if allowInsecure { result[Key.allowInsecure] = .bool(true) }
    if anonymous { result[Key.anonymous] = .bool(true) }
    if allowPrivateNetworkActions { result[Key.allowPrivateNetworkActions] = .bool(true) }
    if reAlert != Defaults.reAlert { result[Key.reAlert] = .bool(reAlert) }
    if reAlertIntervalSeconds != Defaults.reAlertIntervalSeconds {
      result[Key.reAlertIntervalSeconds] = .int(reAlertIntervalSeconds)
    }
    if reAlertMinPriority != Defaults.reAlertMinPriority {
      result[Key.reAlertMinPriority] = .int(reAlertMinPriority)
    }
    if reAlertMaxRepeats != Defaults.reAlertMaxRepeats {
      result[Key.reAlertMaxRepeats] = .int(reAlertMaxRepeats)
    }
    if let pausedUntil { result[Key.pausedUntil] = .string(Self.formatDate(pausedUntil)) }
    let topics = topicSettings.compactMapValues(\.configValue)
    if !topics.isEmpty { result[Key.topicSettings] = .object(topics) }
    if let quiet = quietHours.configValue { result[Key.quietHours] = quiet }
    if let meeting = meeting.configValue { result[Key.meeting] = meeting }
    if let summary = summary.configValue { result[Key.summary] = summary }
    return result
  }

  static func parseDate(_ text: String) -> Date? {
    (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
      ?? (try? Date.ISO8601FormatStyle().parse(text))
  }

  static func formatDate(_ date: Date) -> String {
    date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
  }

  /// Parses file contents; nil when they are empty, malformed or not a JSON object.
  public static func parse(_ data: Data) -> Config? {
    ConfigValue.parseObject(data).map(Config.init(object:))
  }

  /// The bytes to write to the file.
  public func serialized() throws(NtfyError) -> Data {
    try ConfigValue.encodeObject(object)
  }
}

extension Config {
  /// Whether the topic settings keep this message out of the notifications.
  func suppresses(_ message: NtfyMessage) -> Bool {
    topicSettings[message.topic]?.suppresses(message.priority) ?? false
  }

  /// The topics kept out of "All messages", the unread count and the menu bar
  /// (`TopicSettings.isHiddenFromAll`).
  public var hiddenFromAll: Set<String> {
    Set(topicSettings.filter { $0.value.isHiddenFromAll }.keys)
  }

  /// Changes one topic's settings; a topic left at the defaults has no entry. The one write path
  /// of the Settings window, the History window's sidebar and the CLI.
  public mutating func updateTopic(_ topic: String, _ change: (inout TopicSettings) -> Void) {
    var settings = topicSettings[topic] ?? TopicSettings()
    change(&settings)
    topicSettings[topic] = settings == TopicSettings() ? nil : settings
  }
}
