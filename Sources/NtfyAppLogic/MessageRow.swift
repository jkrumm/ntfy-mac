import Foundation
import NtfyCore

/// A message's identity across the UI: the history key, without the server origin.
public struct MessageKey: Sendable, Hashable {
  public let topic: String
  public let id: String

  public init(topic: String, id: String) {
    self.topic = topic
    self.id = id
  }
}

/// One message as a list shows it. Plain values, no markdown, nothing from SwiftUI.
public struct MessageRow: Sendable, Hashable, Identifiable {
  public let key: MessageKey
  /// The message title, else the first line of the body.
  public let title: String
  /// The sender sent a title; otherwise `title` is the first line of the body.
  public let hasTitle: Bool
  public let body: String
  /// The body is markdown, so a preview renders it instead of showing its syntax.
  public let isMarkdown: Bool
  /// The click URL, only when `URLPolicy.openable` lets it through.
  public let clickURL: URL?
  public let priority: Priority
  public let time: Date
  public let isRead: Bool
  public let isAcknowledged: Bool
  /// A question has answer buttons instead of an Acknowledge, and never re-alerts.
  public let isQuestion: Bool
  /// A question of this Mac: its headline and the line under it. nil for every other message.
  public let question: QuestionLines?

  public var id: String { "\(key.topic)/\(key.id)" }
  public var topic: String { key.topic }
  /// The headline a list shows: a question of this Mac is headed by its question, else by `title`.
  public var headline: String { question?.headline ?? title }
  /// High or urgent: worth a marker.
  public var isUrgent: Bool { priority >= .high }

  public init(_ stored: StoredMessage) {
    let message = stored.message
    key = MessageKey(topic: message.topic, id: message.id)
    body = message.body
    isMarkdown = message.isMarkdown
    clickURL = message.click.flatMap(URLPolicy.openable)
    title = Self.title(of: message)
    hasTitle = !(message.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    priority = message.priority
    time = message.time
    isRead = stored.isRead
    isAcknowledged = stored.isAcknowledged
    isQuestion = message.isQuestion
    question = message.isQuestion ? QuestionLines(asker: message.title, body: message.body) : nil
  }

  /// What a list shows under the title: the body, or the rest of it when its first line already
  /// serves as the title. Line breaks stay; the view limits it to one line.
  public var preview: String {
    if let question { return question.line }
    guard !hasTitle else { return body }
    return Self.lines(of: body, isMarkdown: isMarkdown).dropFirst().joined(separator: " ")
  }

  /// What Copy puts on the pasteboard: the title, a blank line, the body. A part that is empty
  /// is left out, and a title taken from the body's first line is not repeated.
  public var copyText: String { MessageCopy.text(title: hasTitle ? title : "", body: body) }

  private static func title(of message: NtfyMessage) -> String {
    if let title = message.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
      return title
    }
    let firstLine = lines(of: message.body, isMarkdown: message.isMarkdown).first
    return firstLine?.trimmingCharacters(in: .whitespaces) ?? message.topic
  }

  /// The lines that are not empty; a markdown heading loses its `#`.
  private static func lines(of body: String, isMarkdown: Bool) -> [String] {
    let lines =
      isMarkdown
      ? MessageBodyRenderer.lines(of: body).map(\.text)
      : body.split(whereSeparator: \.isNewline).map(String.init)
    return lines.filter { !$0.isEmpty }
  }
}

/// A question of this Mac as a list shows it: the question is the headline, and the line under it
/// names who asks, then the detail. The body is the question, then its detail on the lines after.
public struct QuestionLines: Sendable, Hashable {
  /// The question: the body's first line.
  public let headline: String
  /// What the body says after the question, as the detail pane shows it.
  public let detail: String
  /// Who asks, then the detail, on one line.
  public let line: String

  init(asker: String?, body: String) {
    let asker = asker?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let lines = body.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
    headline = lines.first ?? asker
    detail = lines.dropFirst().joined(separator: "\n")
    let inline = lines.dropFirst().joined(separator: " ")
    line = [asker, inline].filter { !$0.isEmpty }.joined(separator: " · ")
  }
}
