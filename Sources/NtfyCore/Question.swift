import Foundation

/// A question asked on this Mac: what is asked, by whom, and the options to answer with. The asking
/// command and the app hold it to the same rules through `problem`.
public struct Question: Sendable, Hashable {
  /// The topic of messages that never went through a server. A server topic can have the same name.
  public static let topic = "local"
  public static let defaultOptions = ["Yes", "No"]
  public static let defaultTimeout: TimeInterval = 300
  public static let maxTimeout: TimeInterval = 24 * 60 * 60

  static let defaultTitle = "ntfy-mac"
  static let optionCount = 2...DeliveryPolicy.maxButtons
  static let maxOptionLength = 64
  static let maxTitleLength = 256
  static let maxBodyLength = 4096

  public let text: String
  public let detail: String?
  public let sender: String?
  public let options: [String]
  public let timeout: TimeInterval

  /// - Parameters:
  ///   - sender: who asks; it becomes the title.
  ///   - options: empty means Yes and No.
  public init(
    _ text: String, detail: String? = nil, sender: String? = nil, options: [String] = [],
    timeout: TimeInterval = Self.defaultTimeout
  ) {
    self.text = Self.trimmed(text)
    self.detail = detail.map(Self.trimmed).flatMap { $0.isEmpty ? nil : $0 }
    self.sender = sender.map(Self.trimmed).flatMap { $0.isEmpty ? nil : $0 }
    self.options = options.isEmpty ? Self.defaultOptions : options.map(Self.trimmed)
    self.timeout = timeout
  }

  /// Why this cannot be asked, as a sentence for the asker; nil when it can.
  public var problem: String? {
    if text.isEmpty { return "The question is empty." }
    if text.contains(where: \.isNewline) {
      return "The question must be one line; put more in the detail."
    }
    if body.count > Self.maxBodyLength {
      return "The question and its detail are over \(Self.maxBodyLength) characters."
    }
    if let sender, sender.count > Self.maxTitleLength {
      return "The sender's name is over \(Self.maxTitleLength) characters."
    }
    guard timeout > 0, timeout <= Self.maxTimeout else {
      return "The timeout must be over 0 and at most \(Int(Self.maxTimeout)) seconds."
    }
    return optionProblem
  }

  private var optionProblem: String? {
    guard Self.optionCount.contains(options.count) else {
      return "A question takes two or three options, or none for Yes and No."
    }
    if options.contains(where: \.isEmpty) { return "An option is empty." }
    if Set(options).count < options.count { return "Two options are the same." }
    if options.contains(where: { $0.contains(where: \.isNewline) }) {
      return "An option must be a single line."
    }
    if options.contains(where: { $0.count > Self.maxOptionLength }) {
      return "An option is over \(Self.maxOptionLength) characters."
    }
    return nil
  }

  /// The question as the message the user is shown; it expires when nobody waits any more.
  public func message(id: String, at now: Date) -> NtfyMessage {
    NtfyMessage(
      id: id, topic: Self.topic, time: now, title: sender ?? Self.defaultTitle, body: body,
      priority: .high, tags: ["question"],
      actions: options.map { MessageAction(kind: .answer, label: $0) },
      expires: now.addingTimeInterval(timeout))
  }

  private var body: String { [text, detail].compactMap(\.self).joined(separator: "\n") }

  private static func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

extension NtfyMessage {
  /// Only the app makes a message with an answer action; one from a server never has any.
  public var isQuestion: Bool { actions.contains { $0.kind == .answer } }

  /// The id of the message that holds the answer to a question.
  public static func answerID(for question: String) -> String { "answer-\(question)" }

  public func isExpiredQuestion(at now: Date) -> Bool {
    isQuestion && (expires ?? .distantPast) <= now
  }

  static func answer(_ option: String, to question: MessageRef, at now: Date) -> NtfyMessage {
    NtfyMessage(
      id: answerID(for: question.id), topic: question.topic, time: now, body: option,
      priority: .low, tags: ["ask-\(question.id)"])
  }
}
