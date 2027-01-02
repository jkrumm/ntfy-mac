import NtfyAppLogic
import NtfyCore
import Observation
import SwiftUI

/// The places of the History window that take the keyboard.
enum HistoryFocus: Hashable {
  case sidebar, list, message, search
}

/// Where the keyboard is in one History window, and what lies over it.
@MainActor @Observable
final class HistoryWindowState {
  /// Where the focus is now.
  private(set) var focus: HistoryFocus?
  /// A focus the window has yet to set.
  var requestedFocus: HistoryFocus?

  /// The size of the message's text; one for the app, so it is read from and written to `defaults`.
  var textSize: MessageTextSize {
    didSet { textSize.save(to: defaults) }
  }
  @ObservationIgnored private let defaults: UserDefaults?
  /// Stands next to the shown message's text view.
  @ObservationIgnored weak var textHandle: MessageTextHandle.Handle?

  /// - Parameter defaults: nil keeps nothing, as the snapshots need.
  init(defaults: UserDefaults? = .standard) {
    self.defaults = defaults
    textSize = MessageTextSize(defaults: defaults)
  }

  var composing = false
  var emojiTopic: String?
  /// The messages a Delete asks about.
  var deleting: HistoryDeletion?
  /// The sidebar view whose "Delete All Messages" asks.
  var deletingAll: HistoryModel.Scope?
  var notice: String?
  var quickLook: URL?
  var saving = false
  /// The search field was just emptied while it had the keyboard.
  var clearedSearch = false

  /// A popover, sheet, question or panel is over the window.
  var isCovered: Bool {
    composing || emojiTopic != nil || deleting != nil || deletingAll != nil || notice != nil
      || quickLook != nil || saving
  }

  /// Menu keys run before a text field gets them: nothing acts on a message while one has the keyboard.
  var allowsMessageCommands: Bool { !isCovered && focus != .search && !isFindingInMessage }

  /// The field of the find bar over the message has the keyboard.
  var isFindingInMessage: Bool {
    guard let scroll = textHandle?.enclosingScrollView, let bar = scroll.findBarView,
      scroll.isFindBarVisible, let responder = scroll.window?.firstResponder as? NSView
    else { return false }
    // A field's keyboard is on the window's field editor, which sits inside the field.
    return responder.isDescendant(of: bar)
  }

  /// Opens the find bar over the shown message. Escape there gives its text the keyboard.
  func findInMessage() {
    guard textHandle?.textView != nil else { return }
    // SwiftUI would take the keyboard back from the text while another place holds its focus.
    requestedFocus = .message
    Task {
      await Task.yield()
      textHandle?.find()
    }
  }

  func moved(to place: HistoryFocus?) {
    focus = place
  }
}

/// The Message menu's view of the front History window. A value, so that the menu follows each change.
struct HistoryCommandTarget {
  let model: HistoryModel
  let state: HistoryWindowState
  let enabled: Set<MessageCommand>
  let isRead: Bool
  let canFind: Bool
  /// A message is shown and nothing lies over the window, so its text can be sized and searched.
  let showsMessage: Bool

  @MainActor
  init(model: HistoryModel, state: HistoryWindowState) {
    self.model = model
    self.state = state
    enabled =
      state.allowsMessageCommands ? Set(MessageCommand.allCases.filter(model.canRun)) : []
    isRead = model.shownGroup?.isRead ?? false
    canFind = !state.isCovered
    showsMessage = !state.isCovered && model.detail != nil
  }

  @MainActor
  func find() {
    guard canFind else { return }
    state.requestedFocus = .search
  }

  @MainActor
  func findInMessage() {
    guard showsMessage else { return }
    state.findInMessage()
  }

  @MainActor
  func resize(_ size: (MessageTextSize) -> MessageTextSize) {
    guard showsMessage else { return }
    state.textSize = size(state.textSize)
  }

  /// Acts if the entry may, on the window as it is now and not as the menu last saw it.
  @MainActor
  func run(_ command: MessageCommand) async {
    guard state.allowsMessageCommands, model.canRun(command) else { return }
    if command == .clear { return await model.clear(model.scope) }
    if command == .readAll { return await model.readAll(model.scope) }
    await runOnMessage(command)
  }

  @MainActor
  private func runOnMessage(_ command: MessageCommand) async {
    guard let key = model.shownKey, let detail = model.detail, let group = model.shownGroup else {
      return
    }
    switch command {
    case .done: await model.done(key)
    case .toggleRead: await model.setRead(!group.isRead, groupOf: key)
    case .remind: await model.remind(.oneHour, key)
    case .copyText: HistoryClipboard.copy(detail.copyText)
    case .delete: state.deleting = await model.deletion(of: key)
    case .openLink: _ = await model.openClickURL()
    case .clear, .readAll: break
    }
  }
}

extension MessageCommand {
  var shortcut: KeyboardShortcut {
    switch self {
    case .done: KeyboardShortcut("d")
    case .clear: KeyboardShortcut("k")
    case .readAll: KeyboardShortcut("k", modifiers: [.command, .shift])
    case .toggleRead: KeyboardShortcut("u", modifiers: [.command, .shift])
    case .remind: KeyboardShortcut("r")
    case .copyText: KeyboardShortcut("c", modifiers: [.command, .shift])
    case .delete: KeyboardShortcut(.delete)
    case .openLink: KeyboardShortcut("o")
    }
  }

  func title(isRead: Bool) -> String {
    switch self {
    case .done: "Done"
    case .clear: "Done All"
    case .readAll: "Read All"
    case .toggleRead: isRead ? "Mark as Unread" : "Mark as Read"
    case .remind: "Remind in an Hour"
    case .copyText: "Copy Text"
    case .delete: "Delete…"
    case .openLink: "Open Link"
    }
  }
}

extension FocusedValues {
  @Entry var historyCommands: HistoryCommandTarget?
}

/// The Message menu. Grey while another window is in front.
struct HistoryMessageCommands: Commands {
  @FocusedValue(\.historyCommands) private var target

  var body: some Commands {
    CommandMenu("Message") {
      entry(.done)
      entry(.clear)
      entry(.readAll)
      entry(.toggleRead)
      entry(.remind)
      Divider()
      entry(.copyText)
      entry(.openLink)
      Divider()
      entry(.delete)
      Divider()
      Button("Find") { target?.find() }
        .keyboardShortcut("f")
        .disabled(target?.canFind != true)
      Button("Find in Message") { target?.findInMessage() }
        .keyboardShortcut("f", modifiers: [.command, .option])
        .disabled(target?.showsMessage != true)
      Divider()
      size("Bigger", "+") { $0.bigger }
      size("Smaller", "-") { $0.smaller }
      size("Actual Size", "0") { _ in .actual }
    }
  }

  private func size(
    _ title: String, _ key: KeyEquivalent,
    _ change: @escaping (MessageTextSize) -> MessageTextSize
  ) -> some View {
    Button(title) { target?.resize(change) }
      .keyboardShortcut(key)
      .disabled(target?.showsMessage != true)
  }

  private func entry(_ command: MessageCommand) -> some View {
    Button(command.title(isRead: target?.isRead ?? false)) {
      guard let target else { return }
      Task { await target.run(command) }
    }
    .keyboardShortcut(command.shortcut)
    .disabled(target?.enabled.contains(command) != true)
  }
}
