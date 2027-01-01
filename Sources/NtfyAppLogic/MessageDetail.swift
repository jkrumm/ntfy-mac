import Foundation
import NtfyCore

/// One message as the detail pane shows it. Plain values; the view renders markdown, images and
/// emoji from them.
public struct MessageDetail: Sendable, Hashable, Identifiable {
  public struct Action: Sendable, Hashable, Identifiable {
    /// The place in the message's actions; what `HistoryModel.perform` takes.
    public let index: Int
    public let label: String
    /// `view`, `http`, `broadcast`, `copy` or the sender's own name.
    public let kind: String
    /// The target when it may be opened (`URLPolicy.openable`); nil otherwise.
    public let url: URL?
    /// `ActionPolicy` lets it run on a Mac, at once or after a question.
    public let canRun: Bool

    public var id: Int { index }
  }

  /// Where a question stands.
  public enum QuestionStatus: Sendable, Hashable {
    /// Waits for one of these.
    case open([Action])
    case answered(String)
    /// Nobody waits any more: it expired, or it was marked done without an answer.
    case closed
  }

  /// The options of a question and what became of it.
  public struct Question: Sendable, Hashable {
    let options: [Action]
    let answer: String?
    let stored: StoredMessage
    public var expires: Date? { stored.message.expires }

    public func status(at now: Date) -> QuestionStatus {
      if let answer { return .answered(answer) }
      return stored.isOpenQuestion(at: now) ? .open(options) : .closed
    }
  }

  public struct Attachment: Sendable, Hashable {
    public let name: String
    public let mimeType: String?
    public let size: Int64?
    public let isImage: Bool
    /// The server no longer has the file.
    public let isExpired: Bool
    /// What `AttachmentFetching` takes.
    public let source: MessageAttachment
  }

  public let key: MessageKey
  public let title: String
  /// The sender sent a title; otherwise `title` is the first line of the body.
  public let hasTitle: Bool
  public let body: String
  /// `title` is not also in `body`: the sender's own, or a question's first line, which `body`
  /// leaves out.
  public let showsTitle: Bool
  /// The body is markdown (`content_type: text/markdown`); otherwise show it as plain text.
  public let isMarkdown: Bool
  /// The tags as emoji where a name is known, else the name itself.
  public let tagLabels: [String]
  public let priority: Priority
  public let time: Date
  public let isRead: Bool
  public let isAcknowledged: Bool
  /// When the message comes back as a reminder.
  public let remindAt: Date?
  /// The click URL, only when `URLPolicy.openable` lets it through.
  public let clickURL: URL?
  /// The sender's buttons; a question's options are in `question`.
  public let actions: [Action]
  public let question: Question?
  public let attachment: Attachment?

  public var id: String { "\(key.topic)/\(key.id)" }

  /// What Copy puts on the pasteboard: the title, a blank line, the body. A part that is empty
  /// is left out, and a title taken from the body's first line is not repeated.
  public let copyText: String

  /// - Parameter answer: the option the user chose, when the message is an answered question.
  public init(_ stored: StoredMessage, answer: String? = nil, now: Date) {
    let message = stored.message
    let row = MessageRow(stored)
    key = row.key
    title = row.headline
    hasTitle = !(message.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    body = row.question?.detail ?? message.body
    showsTitle = hasTitle || row.question != nil
    copyText = row.copyText
    isMarkdown = message.isMarkdown
    tagLabels = message.tags.map { TagEmoji.emoji(for: $0) ?? $0 }
    priority = message.priority
    time = message.time
    isRead = stored.isRead
    isAcknowledged = stored.isAcknowledged
    remindAt = stored.remindAt
    clickURL = message.click.flatMap(URLPolicy.openable)
    let all = message.actions.enumerated().map { Action($1, at: $0) }
    actions = all.filter { $0.kind != MessageAction.Kind.answer.name }
    question =
      message.isQuestion
      ? Question(
        options: all.filter { $0.kind == MessageAction.Kind.answer.name }, answer: answer,
        stored: stored) : nil
    attachment = message.attachment.map { Attachment($0, now: now) }
  }
}

extension MessageDetail.Action {
  fileprivate init(_ source: MessageAction, at index: Int) {
    self.index = index
    label = source.label
    kind = source.kind.name
    url = source.url.flatMap(URLPolicy.openable)
    // The config decides only whether to ask, never whether to refuse.
    canRun =
      if case .deny = ActionPolicy.evaluate(source, config: Config()) { false } else { true }
  }
}

extension MessageDetail.Attachment {
  fileprivate init(_ source: MessageAttachment, now: Date) {
    let fallback = source.url.lastPathComponent
    name = source.name ?? (fallback.isEmpty ? "Attachment" : fallback)
    mimeType = source.mimeType
    size = source.size
    isImage = source.isImage
    isExpired = source.expires.map { $0 <= now } ?? false
    self.source = source
  }
}
