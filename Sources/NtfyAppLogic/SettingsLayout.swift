import NtfyCore

/// The sections of the Settings window and the catalog settings each one shows. The window is
/// built from this list, and `SettingsModel.exposedSettings` is derived from it, so a setting the
/// UI shows is always one the catalog (and so the CLI) has.
public enum SettingsSection: String, Sendable, CaseIterable, Identifiable {
  case server, topics, sounds, reAlert, quietHours, meetings, summary, general

  /// The section the window opens at, from the one used last; Server without one, or when the
  /// stored name is no section (any more).
  public static func restored(from stored: String?) -> SettingsSection {
    stored.flatMap(SettingsSection.init(rawValue:)) ?? .server
  }

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .server: "Server"
    case .topics: "Topics"
    case .sounds: "Sounds & dismiss"
    case .reAlert: "Re-alert"
    case .quietHours: "Quiet hours"
    case .meetings: "Meetings"
    case .summary: "Away digest"
    case .general: "General"
    }
  }

  public var symbol: String {
    switch self {
    case .server: "server.rack"
    case .topics: "number"
    case .sounds: "speaker.wave.2"
    case .reAlert: "bell.badge"
    case .quietHours: "moon"
    case .meetings: "video"
    case .summary: "text.badge.star"
    case .general: "gearshape"
    }
  }

  /// The settings this section edits. "I am presenting" is in no section: it is one of the menu
  /// bar panel's pause options. The sound list, the sound preview and the notification
  /// permission are catalog entries too, but the window shows them as the sound picker's
  /// options, a button and a status, not as settings of their own.
  public var settings: [SettingID] {
    switch self {
    case .server: [.serverURL, .token, .anonymous, .allowInsecure, .allowPrivateNetworkActions]
    case .topics:
      [
        .topicSubscribe, .topicUnsubscribe, .topicMute, .topicMinPriority, .topicEmoji,
        .topicHideFromAll,
      ]
    case .sounds: [.sounds, .dismiss]
    case .reAlert: [.reAlert, .reAlertIntervalSeconds, .reAlertMinPriority, .reAlertMaxRepeats]
    case .quietHours:
      [
        .quietHoursEnabled, .quietHoursStart, .quietHoursEnd, .quietHoursUrgentBypass,
        .quietHoursDigest,
      ]
    case .meetings: [.meetingMode, .meetingUrgentBypass]
    case .summary:
      [
        .summaryEnabled, .summaryEngine, .summaryProvider, .summaryEndpoint, .summaryKey,
        .summaryModel,
        .summaryMinAwayMinutes,
      ]
    case .general: [.loginItem, .pause]
    }
  }
}

/// A row label from the catalog, so the window and the docs name a setting the same way.
public func settingLabel(_ id: SettingID) -> String { SettingsCatalog.entry(id).label }

// One flat case per setting, so a new setting does not compile without its sentence.
// swiftlint:disable cyclomatic_complexity
/// What changing the setting does, in one sentence, for its tooltip.
public func settingSentence(_ id: SettingID) -> String {
  switch id {
  case .serverURL: "The ntfy server that messages come from."
  case .token: "Signs in to the server with your access token."
  case .anonymous: "Reads public topics without an account, or signs in with a token."
  case .allowInsecure: "Lets your access token travel over plain http."
  case .allowPrivateNetworkActions:
    "Lets message buttons reach devices on your own network without asking first."
  case .topicSubscribe: "Adds a topic to the ones ntfy-mac reads."
  case .topicUnsubscribe: "Stops reading a topic that you added here."
  case .topicMute: "Keeps the topic's messages without notifying you."
  case .topicMinPriority: "Sets how urgent a message of this topic has to be to notify you."
  case .topicEmoji: "Shows an emoji in front of the topic and its notification titles."
  case .topicHideFromAll: "Shows or hides this topic in All messages."
  case .topicRun: "Runs a program of yours for each new message of the topic."
  case .sounds, .soundList: "Sets the sound that a message of this priority plays."
  case .soundPreview: "Plays the chosen sound once."
  case .dismiss: "Sets how long a notification of this priority stays on screen."
  case .quietHoursEnabled: "Holds notifications back during the hours below."
  case .quietHoursStart: "Sets when quiet hours begin."
  case .quietHoursEnd: "Sets when quiet hours end."
  case .quietHoursUrgentBypass: "Lets urgent messages notify during quiet hours."
  case .quietHoursDigest: "Shows one summary of the held messages when quiet hours end."
  case .reAlert: "Notifies again while a message waits for Done."
  case .reAlertIntervalSeconds: "Sets the time between two reminders."
  case .reAlertMinPriority: "Sets which priority is high enough to be reminded."
  case .reAlertMaxRepeats: "Sets how often one message reminds you."
  case .summaryEnabled: "Sums up what came while you were away."
  case .summaryEngine: "Chooses what writes the summary line."
  case .summaryProvider: "Chooses the service that writes the summary."
  case .summaryEndpoint: "The address that the summary request goes to."
  case .summaryKey: "The key that the summary service asks for."
  case .summaryModel: "The model that writes the summary."
  case .summaryMinAwayMinutes: "Sets how long you are away before a summary shows."
  case .meetingMode: "Chooses what happens to notifications during a meeting."
  case .meetingUrgentBypass: "Lets urgent messages notify during a meeting."
  case .presenting: "Holds notifications for an hour while you share your screen."
  case .loginItem: "Starts ntfy-mac when you log in."
  case .pause: "Ends the pause, so notifications come through again."
  case .notificationPermission: "Says whether macOS shows the notifications."
  }
}
// swiftlint:enable cyclomatic_complexity

/// The command that does the same from a terminal, for a tooltip.
public func settingCommandHint(_ id: SettingID) -> String {
  SettingsCatalog.entry(id).example.map { "Terminal: \($0)" } ?? ""
}
