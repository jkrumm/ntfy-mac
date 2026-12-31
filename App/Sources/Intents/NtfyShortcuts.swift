import AppIntents

/// The actions as the system offers them without any setup.
struct NtfyShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: PauseAlertsIntent(), phrases: ["Pause \(.applicationName) alerts"],
      shortTitle: "Pause Alerts", systemImageName: "bell.slash")
    AppShortcut(
      intent: ResumeAlertsIntent(), phrases: ["Resume \(.applicationName) alerts"],
      shortTitle: "Resume Alerts", systemImageName: "bell")
    AppShortcut(
      intent: ClearAlertsIntent(), phrases: ["Clear \(.applicationName) alerts"],
      shortTitle: "Clear Alerts", systemImageName: "checkmark.circle")
    AppShortcut(
      intent: SendMessageIntent(), phrases: ["Send a message with \(.applicationName)"],
      shortTitle: "Send Message", systemImageName: "paperplane")
  }
}
