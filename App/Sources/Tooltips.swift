import BasaltCore
import NtfyAppLogic
import NtfyCore

/// Every tooltip of the app's controls. In one place, so that the same control says the same in
/// each window, and the snapshot that draws one shows the real text.
enum Tooltips {
  /// A setting's control: its name, what it does, and last the command that does the same.
  static func setting(
    _ id: SettingID, title: String? = nil, disabledBecause: String? = nil
  ) -> MacTooltip {
    command(
      title ?? settingLabel(id), settingSentence(id), settingCommandHint(id),
      disabledBecause: disabledBecause)
  }

  /// A title, a sentence and, on a line of its own, the terminal command.
  static func command(
    _ title: String, _ sentence: String, _ hint: String, disabledBecause: String? = nil
  ) -> MacTooltip {
    func withHint(_ text: String) -> String { hint.isEmpty ? text : "\(text)\n\(hint)" }
    return MacTooltip(
      title, withHint(sentence), disabledBecause: disabledBecause.map(withHint))
  }

  // MARK: Done and read

  static func doneAll(enabled: Bool) -> MacTooltip {
    MacTooltip(
      "Done All", "Marks everything open here as done and read.", shortcut: "⌘K",
      disabledBecause: enabled ? nil : "Nothing here waits for Done.")
  }

  static func readAll(enabled: Bool) -> MacTooltip {
    MacTooltip(
      "Read All", "Marks everything here as read. Open messages stay open.", shortcut: "⇧⌘K",
      disabledBecause: enabled ? nil : "Nothing here is unread.")
  }

  static let done = MacTooltip(
    "Done", "Marks these messages as done and read.", shortcut: "⌘D")

  // MARK: Menu bar panel

  static let pause = MacTooltip(
    "Pause", "Holds notifications for as long as you choose.", shortcut: "P")
  static let more = MacTooltip("More", "Opens settings and Quit.")
  static let resume = MacTooltip("Resume", "Ends the pause, so notifications come through again.")
  static let openHistory = MacTooltip("History", "Opens every message in a window.", shortcut: "⌘Y")
  static let openRow = MacTooltip("Open", "Shows the chosen messages in History.", shortcut: "↩")
  static let reconnect = MacTooltip("Reconnect", "Connects to the server again now.")
  static let permissionSettings = MacTooltip(
    "Settings", "Shows what macOS needs before it shows notifications.")
  static let serverSettings = MacTooltip("Settings", "Opens the server settings.")
  static let setUp = MacTooltip("Set Up…", "Connects ntfy-mac to your server.")
  static let dismissNotice = MacTooltip("Dismiss", "Hides this notice.")
  static let update = MacTooltip("Update", "Checks for the new version and offers to install it.")

  // MARK: History

  static let filter = MacTooltip(
    "Filter", "Shows only unread messages. The menu filters by priority and date.")
  static let newMessage = MacTooltip("New Message", "Writes a message and sends it to a topic.")
  static let remind = MacTooltip(
    "Remind", "Shows this message again later. The shortcut picks one hour.", shortcut: "⌘R")
  static let delete = MacTooltip(
    "Delete", "Removes this message from the history on this Mac, after asking.", shortcut: "⌘⌫")
  static let moreActions = MacTooltip("More", "Marks as read or unread, or copies the message.")
  static let groupTimes = MacTooltip("Time", "Shows another message of this group.")
  static let showAll = MacTooltip("Show All", "Leaves the filter and shows every message.")
  static let clearFilters = MacTooltip("Clear", "Removes the filters and the search.")
  static let retryMessage = MacTooltip("Try Again", "Reads this message from the history again.")
  static let urgentWaiting = MacTooltip("Urgent", "An urgent message waits for Done.")
  static let acknowledged = MacTooltip("Done", "These messages are marked as done.")

  static func priority(_ name: String) -> MacTooltip {
    MacTooltip("\(name) priority", "How urgent the sender says this message is.")
  }

  static func send(enabled: Bool) -> MacTooltip {
    MacTooltip(
      "Send", "Sends the message to the chosen topic.", shortcut: "⌘↩",
      disabledBecause: enabled ? nil : "There is no message to send yet.")
  }

  static let cancelMessage = MacTooltip("Cancel", "Closes without sending.", shortcut: "esc")

  /// A sender's button: what pressing it does, or why it cannot be pressed.
  static func senderAction(_ action: MessageDetail.Action, running: Bool) -> MacTooltip {
    let sentence =
      switch (action.kind, action.canRun) {
      case ("view", true): "Opens the sender's link."
      case ("view", false): "This link cannot be opened."
      case ("http", true): "Sends the sender's request."
      case ("http", false): "This request has no target."
      case ("copy", true): "Copies the sender's text."
      case ("copy", false): "There is nothing to copy."
      case ("answer", true): "Sends this answer to the sender."
      default: "This button does not work on a Mac."
      }
    let blocked = running ? "This button is still running." : sentence
    return MacTooltip(
      action.label, sentence, disabledBecause: action.canRun && !running ? nil : blocked)
  }

  static func removeEmoji(enabled: Bool) -> MacTooltip {
    MacTooltip(
      "Remove", "Takes the emoji off this topic.",
      disabledBecause: enabled ? nil : "This topic has no emoji.")
  }

  static let cancelEmoji = MacTooltip("Cancel", "Closes without saving.", shortcut: "esc")
  static let saveEmoji = MacTooltip("Save", "Saves the emoji for this topic.", shortcut: "↩")

  // MARK: Attachments

  static let loadAttachment = MacTooltip("Load", "Downloads the attachment to this Mac.")
  static let cancelAttachment = MacTooltip("Cancel", "Stops the download.")
  static let retryAttachment = MacTooltip("Try Again", "Starts the download again.")
  static let quickLook = MacTooltip("Quick Look", "Previews the attachment without opening an app.")
  static let reveal = MacTooltip("Reveal in Finder", "Shows the downloaded file in its folder.")
  static let saveAs = MacTooltip("Save As…", "Saves a copy where you choose.")

  // MARK: Settings and setup

  static let resetSounds = command(
    "Reset all to defaults", "Puts back every sound and dismiss time.",
    "Terminal: ntfy-mac config sounds reset, ntfy-mac config dismiss reset")

  static func resetPriority(_ title: String) -> MacTooltip {
    MacTooltip("Reset", "Puts back the default sound and dismiss time for \(title).")
  }

  static func testAndSave(enabled: Bool) -> MacTooltip {
    MacTooltip(
      "Test and save", "Connects once and saves the server if that works.",
      disabledBecause: enabled ? nil : "Enter a server address first.")
  }

  static func saveSummary() -> MacTooltip {
    MacTooltip("Save", "Saves the address, the model and a new key.")
  }

  static func removeSummaryKey(enabled: Bool) -> MacTooltip {
    command(
      "Remove key", "Deletes the saved key from the Keychain.",
      "Terminal: ntfy-mac config summary-key clear",
      disabledBecause: enabled ? nil : "No key is saved.")
  }

  static func testSummary(enabled: Bool) -> MacTooltip {
    command(
      "Test", "Asks the summary service for one reply.", "Terminal: ntfy-mac summary --test",
      disabledBecause: enabled ? nil : "A test is running.")
  }

  static let setUpAgain = MacTooltip("Set up again…", "Opens the setup window again.")
  static let openNotificationSettings = MacTooltip(
    "Open Notification Settings", "Opens the notification pane of System Settings.")
  static func allowNotifications(enabled: Bool) -> MacTooltip {
    MacTooltip(
      "Allow notifications", "Asks macOS to let ntfy-mac show notifications.",
      disabledBecause: enabled ? nil : "macOS is still asking.")
  }
  static let later = MacTooltip("Later", "Closes the setup. Settings has the same fields.")
  static func connect(enabled: Bool) -> MacTooltip {
    MacTooltip(
      "Connect", "Connects to the server and saves it.",
      disabledBecause: enabled ? nil : "Fill in the server and how to sign in first.")
  }
  static let finishSetup = MacTooltip("Done", "Finishes the setup.")
  static let subscribe = MacTooltip("Subscribe", "Adds the topic to the ones ntfy-mac reads.")
  static func sendTest(enabled: Bool) -> MacTooltip {
    MacTooltip(
      "Send a message", "Sends a test message to the chosen topic.",
      disabledBecause: enabled ? nil : "A message cannot be sent right now.")
  }
  static let copyCommand = MacTooltip("Copy", "Copies this command for a terminal.")
}
