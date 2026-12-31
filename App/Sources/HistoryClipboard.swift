import AppKit
import NtfyCore

/// Plain text onto the general pasteboard: the History window's Copy commands and a sender's
/// copy button.
enum HistoryClipboard {
  @discardableResult
  static func copy(_ text: String) -> Bool {
    NSPasteboard.general.clearContents()
    return NSPasteboard.general.setString(text, forType: .string)
  }
}
