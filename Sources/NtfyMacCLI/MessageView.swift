import Foundation
import NtfyCore

/// The text renderings of messages.
enum MessageText {
  static func timestamp(_ date: Date) -> String {
    date.formatted(Date.ISO8601FormatStyle())
  }

  /// One line per message, newest first as given: time, topic, priority, state, id, summary.
  static func table(_ entries: [StoredMessage]) -> String {
    guard !entries.isEmpty else { return "No messages." }
    let width = entries.map(\.message.topic.count).max() ?? 0
    return entries.map { entry in
      let message = entry.message
      let flags = (entry.isRead ? "-" : "U") + (entry.isAcknowledged ? "-" : "A")
      let topic = message.topic.padding(toLength: width, withPad: " ", startingAt: 0)
      return "\(timestamp(message.time))  \(topic)  p\(message.priority.rawValue)  \(flags)  "
        + "\(message.id)  \(summary(message))"
    }.joined(separator: "\n")
  }

  /// The complete message, for `read` and `wait`.
  static func full(_ entry: StoredMessage) -> String {
    let message = entry.message
    var lines = ["\(message.topic)/\(message.id)  \(timestamp(message.time))"]
    if let title = message.title, !title.isEmpty { lines.append("Title:    \(title)") }
    lines.append("Priority: \(message.priority.rawValue)")
    if !message.tags.isEmpty { lines.append("Tags:     \(message.tags.joined(separator: ", "))") }
    if let click = message.click { lines.append("Click:    \(click.absoluteString)") }
    if let attachment = message.attachment {
      lines.append("File:     \(attachment.name ?? attachment.url.lastPathComponent)")
      lines.append("          \(attachment.url.absoluteString)")
    }
    let state = entry.isRead ? "read" : "unread"
    lines.append("State:    \(state), \(entry.isAcknowledged ? "acknowledged" : "unacknowledged")")
    lines += ["", message.body]
    return lines.joined(separator: "\n")
  }

  private static func summary(_ message: NtfyMessage) -> String {
    let flat = message.body.split(whereSeparator: \.isNewline).joined(separator: " ")
    let text = shortened(flat)
    guard let title = message.title, !title.isEmpty else { return text }
    return "\(title): \(text)"
  }

  /// At most 80 characters, for a line in a list.
  static func shortened(_ text: String) -> String {
    text.count > 80 ? text.prefix(79) + "…" : text
  }
}
