import Foundation
import NtfyCore
import NtfyIPC

struct TopicStats: Encodable, Equatable {
  let topic: String
  let total: Int
  let unread: Int
  let unacknowledged: Int
}

struct HistoryStats: Encodable, Equatable {
  let total: Int
  /// Without the topics kept out of "All messages", like the app's count.
  let unread: Int
  /// Only from the priority on that asks for an acknowledgement (`reAlertMinPriority`).
  let unacknowledged: Int
  /// What `glance` counts; nil when the config, which decides it, cannot be read.
  let open: Int?
  let older: Int?
  let lastMessageAt: Date?
  let topics: [TopicStats]

  private enum CodingKeys: String, CodingKey {
    case total, unread, unacknowledged, open, older, lastMessageAt, topics
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(total, forKey: .total)
    try container.encode(unread, forKey: .unread)
    try container.encode(unacknowledged, forKey: .unacknowledged)
    try container.encode(open, forKey: .open)
    try container.encode(older, forKey: .older)
    try container.encode(lastMessageAt, forKey: .lastMessageAt)
    try container.encode(topics, forKey: .topics)
  }

  /// Counts over `entries` (newest first). `glance` is nil when the config cannot be read.
  init(_ entries: [StoredMessage], config: Config, glance: Glance?) {
    let hidden = config.hiddenFromAll
    let isUnread = { (entry: StoredMessage) in
      !entry.isRead && !hidden.contains(entry.message.topic)
    }
    let waits = { (entry: StoredMessage) in
      !entry.isAcknowledged && entry.message.priority.rawValue >= config.reAlertMinPriority
    }
    total = entries.count
    unread = entries.filter(isUnread).count
    unacknowledged = entries.filter(waits).count
    open = glance?.open.count
    older = glance?.older.count
    lastMessageAt = entries.first?.message.time
    topics = Dictionary(grouping: entries, by: \.message.topic).map { topic, group in
      TopicStats(
        topic: topic, total: group.count, unread: group.filter(isUnread).count,
        unacknowledged: group.filter(waits).count)
    }.sorted { $0.topic < $1.topic }
  }
}

/// Meetings in `status`. Detection runs in the app, so without it only the manual override
/// (read from the config file) and the mode are known; `active` is then the override alone.
struct MeetingStatus: Encodable, Equatable {
  /// `off` or `pause`.
  var mode: String
  /// Notifications are held back because of a meeting.
  var active: Bool
  /// `app`, `huddle`, `browser` or `presenting`; nil when not active.
  var reason: String?
  var detail: String?
  var presenting: Bool

  private enum CodingKeys: String, CodingKey { case mode, active, reason, detail, presenting }

  /// Every key is present; unknown values are `null`.
  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(mode, forKey: .mode)
    try container.encode(active, forKey: .active)
    try container.encode(reason, forKey: .reason)
    try container.encode(detail, forKey: .detail)
    try container.encode(presenting, forKey: .presenting)
  }

  /// From the app's answer, or from the config file when the app is down or too old to say.
  init(mode: MeetingMode, app: MeetingSummary?, settings: MeetingSettings, now: Date) {
    self.mode = mode.rawValue
    if let app {
      active = app.active
      reason = app.reason
      detail = app.detail
      presenting = app.presenting
      return
    }
    presenting = settings.isPresenting(at: now)
    active = presenting
    reason = presenting ? MeetingReason.presenting.code : nil
    detail = nil
  }

  var text: String {
    guard active else { return mode == MeetingMode.off.rawValue ? "off" : "on, no meeting" }
    let why = reason.flatMap { code in
      switch code {
      case "presenting": "presenting"
      case "huddle": "Slack huddle"
      case "browser": "\(detail ?? "browser") call"
      default: detail
      }
    }
    return "in a meeting\(why.map { " (\($0))" } ?? ""), notifications held back"
  }
}

/// What `status --json` prints. Every key is always present; unknown values are `null`.
struct StatusReport: Encodable {
  var running: Bool
  var version = Version.current
  var appVersion: String?
  var connection: String?
  var configured: Bool
  var server: String?
  /// Known from files: local additions, `NTFY_TOPICS` and the history; not the live server list.
  var topics: [String]
  var paused: Bool
  var pausedUntil: Date?
  var permission: PermissionSummary?
  var meeting: MeetingStatus
  var history: HistoryStats
  var health: HealthStatus
  /// For the text only: no server because the config file cannot be read.
  var configUnreadable = false

  private enum CodingKeys: String, CodingKey {
    case running, version, appVersion, connection, configured, server, topics, paused
    case pausedUntil, permission, meeting, history, health
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(running, forKey: .running)
    try container.encode(version, forKey: .version)
    try container.encode(appVersion, forKey: .appVersion)
    try container.encode(connection, forKey: .connection)
    try container.encode(configured, forKey: .configured)
    try container.encode(server, forKey: .server)
    try container.encode(topics, forKey: .topics)
    try container.encode(paused, forKey: .paused)
    try container.encode(pausedUntil, forKey: .pausedUntil)
    try container.encode(permission, forKey: .permission)
    try container.encode(meeting, forKey: .meeting)
    try container.encode(history, forKey: .history)
    try container.encode(health, forKey: .health)
  }

  func text() -> String {
    var lines = ["ntfy-mac status (\(version))", ""]
    if running {
      lines.append("  App:         running (\(appVersion ?? "?"), \(connection ?? "unknown"))")
    } else {
      lines.append("  App:         not running (start it with: ntfy-mac start)")
    }
    let missing =
      configUnreadable
      ? "unknown (config unreadable; run: ntfy-mac doctor)"
      : "not configured (run: ntfy-mac setup)"
    let address = server.map {
      configured ? $0 : "\($0) (not configured: no token; run: ntfy-mac setup)"
    }
    lines.append("  Server:      \(address ?? missing)")
    lines.append("  Paused:      \(pauseText)")
    lines.append("  Meeting:     \(meeting.text)")
    lines.append("  Permissions: \(permissionText)")
    lines.append("  History:     \(historyText)")
    lines.append(
      "  Topics:      \(topics.isEmpty ? "(none known)" : topics.joined(separator: ", "))")
    return lines.joined(separator: "\n")
  }

  private var pauseText: String {
    guard let pausedUntil, paused else { return "no" }
    return PauseWindow.isIndefinite(pausedUntil)
      ? "yes, until resume" : "until \(MessageText.timestamp(pausedUntil))"
  }

  private var permissionText: String {
    guard let permission else { return "unknown (app not running)" }
    guard !permission.problems.isEmpty else { return permission.usable ? "ok" : "not usable" }
    let codes = permission.problems.map(\.code).joined(separator: ", ")
    return (permission.usable ? "allowed, with caveats: " : "not usable: ") + codes
  }

  private var historyText: String {
    var text = "\(history.total) message(s), \(history.unread) unread, "
    text += "\(history.unacknowledged) unacknowledged"
    if let open = history.open { text += ", \(open) open" }
    if let older = history.older, older > 0 { text += " and \(older) older" }
    if let last = history.lastMessageAt { text += ", last \(MessageText.timestamp(last))" }
    return text
  }
}
