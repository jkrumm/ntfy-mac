import Foundation

/// The one Copy of a message, for the detail bar and the row menu.
enum MessageCopy {
  /// Title and body with a blank line between; whichever is blank is left out.
  static func text(title: String, body: String) -> String {
    [part(title), part(body)].filter { !$0.isEmpty }.joined(separator: "\n\n")
  }

  /// A title or a body as it is copied and shown; empty when it is blank.
  static func part(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
