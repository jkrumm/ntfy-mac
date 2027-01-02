import Foundation

/// What the user decided for one topic. A topic without settings behaves like the defaults.
public struct TopicSettings: Sendable, Hashable {
  /// Stored in the history, never notified, and kept out of "All messages" (`isHiddenFromAll`).
  public var mute: Bool
  /// Messages below this priority (1...5) are stored but not notified; nil means no filter.
  public var minPriority: Int?
  /// Prefixed to the notification title.
  public var emoji: String?
  /// The stored choice to keep the topic out of "All messages" while it still notifies. Read
  /// `isHiddenFromAll` for what applies.
  public var hideFromAll: Bool
  /// Absolute path of the executable started for each new message (`ScriptDispatcher`); nil runs
  /// nothing.
  public var run: String?
  /// The server `run` was chosen on (`ServerOrigin.key`); it runs for no other one.
  public var runOrigin: String?

  /// Left out of "All messages" in the History window, its unread and total counts and the menu
  /// bar's badge and recent rows: muted or hidden. Still in the topic's own view and in the
  /// unacknowledged view.
  public var isHiddenFromAll: Bool { mute || hideFromAll }

  public init(
    mute: Bool = false, minPriority: Int? = nil, emoji: String? = nil, hideFromAll: Bool = false,
    run: String? = nil, runOrigin: String? = nil
  ) {
    self.run = run
    self.runOrigin = runOrigin
    self.mute = mute
    self.minPriority = minPriority.map { Priority(clamping: $0).rawValue }
    self.emoji = emoji
    self.hideFromAll = hideFromAll
  }

  /// The value an emoji field stores: trimmed, and nil for blank or nil.
  public static func normalizedEmoji(_ emoji: String?) -> String? {
    let trimmed = emoji?.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.flatMap { $0.isEmpty ? nil : $0 }
  }

  /// Whether a message of this priority is stored without a notification.
  public func suppresses(_ priority: Priority) -> Bool {
    if mute { return true }
    guard let minPriority else { return false }
    return priority.rawValue < minPriority
  }

  private enum Key {
    static let mute = "mute"
    static let minPriority = "minPriority"
    static let emoji = "emoji"
    static let hideFromAll = "hideFromAll"
    static let run = "run"
    static let runOrigin = "runOrigin"
  }

  /// Reads one topic's object; wrong-typed fields read as their default, and nil means the value
  /// is not an object.
  init?(value: ConfigValue) {
    guard let object = value.objectValue else { return nil }
    self.init(
      mute: object[Key.mute]?.isTrue ?? false,
      minPriority: object[Key.minPriority]?.intValue,
      emoji: Self.normalizedEmoji(object[Key.emoji]?.stringValue),
      hideFromAll: object[Key.hideFromAll]?.isTrue ?? false,
      run: object[Key.run]?.stringValue, runOrigin: object[Key.runOrigin]?.stringValue)
  }

  /// The JSON to write, or nil when every field is at its default.
  var configValue: ConfigValue? {
    var object: [String: ConfigValue] = [:]
    if mute { object[Key.mute] = .bool(true) }
    if let minPriority { object[Key.minPriority] = .int(minPriority) }
    if let emoji, !emoji.isEmpty { object[Key.emoji] = .string(emoji) }
    if hideFromAll { object[Key.hideFromAll] = .bool(true) }
    if let run { object[Key.run] = .string(run) }
    if let runOrigin { object[Key.runOrigin] = .string(runOrigin) }
    return object.isEmpty ? nil : .object(object)
  }
}
