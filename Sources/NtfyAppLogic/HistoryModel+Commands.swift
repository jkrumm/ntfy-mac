import NtfyCore

/// The entries of the Message menu that act on a message. Each does what the window's control for it does.
public enum MessageCommand: CaseIterable, Sendable {
  /// `clear` is "Done All".
  case done, clear, readAll, toggleRead, remind, copyText, delete, openLink
}

extension HistoryModel {
  /// Whether the entry has something to act on. Done All and Read All take the
  /// shown view, the others the message on screen.
  public func canRun(_ command: MessageCommand) -> Bool {
    if command == .clear { return canClear(scope) }
    if command == .readAll { return canRead(scope) }
    guard shownKey != nil, let group = shownGroup else { return false }
    switch command {
    case .done: return canDone(group)
    case .openLink: return detail?.clickURL != nil
    case .clear, .readAll, .toggleRead, .remind, .copyText, .delete: return true
    }
  }
}
