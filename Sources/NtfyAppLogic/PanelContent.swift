import Foundation
import NtfyCore

/// A button a panel row shows openly: an option of a question, or a sender's `view` or `http`
/// action. It names its message, so a newer one never takes over a press.
public struct PanelButton: Sendable, Hashable, Identifiable {
  public let message: MessageKey
  /// The place in the message's actions; what `ResponseHandler.run` takes.
  public let index: Int
  public let label: String
  /// An option of a question, which answers it.
  public let isAnswer: Bool

  public var id: Int { index }

  public init(message: MessageKey, index: Int, label: String, isAnswer: Bool) {
    self.message = message
    self.index = index
    self.label = label
    self.isAnswer = isAnswer
  }

  /// The buttons of one message, as many as a banner has; a question that was answered or
  /// acknowledged has none.
  static func buttons(of stored: StoredMessage) -> [PanelButton] {
    let message = stored.message
    if message.isQuestion, stored.isAcknowledged { return [] }
    let key = MessageKey(topic: message.topic, id: message.id)
    // The config decides only whether to ask, never which buttons there are.
    let shown = DeliveryPolicy.senderButtons(of: message, config: Config())
    return shown.prefix(DeliveryPolicy.maxButtons).compactMap { button in
      button.actionIndex.map {
        PanelButton(
          message: key, index: $0, label: button.title, isAnswer: button.action == .answer)
      }
    }
  }
}

extension MessageGroup {
  func holdsOpenQuestion(at now: Date) -> Bool {
    messages.contains { $0.isOpenQuestion(at: now) }
  }
}

/// One group as the menu bar panel lists it.
public struct PanelRow: Sendable, Hashable, Identifiable {
  public enum Mark: Sendable, Hashable {
    /// A monitor that is down, or a message of the highest priority.
    case alarm
    case open
    /// New, but nothing waits.
    case none
  }

  public let group: MessageGroup
  public let mark: Mark
  public let title: String
  /// The topic, how often it happened and the first line of the text.
  /// A question of this Mac starts with its asker instead of a topic.
  public let detail: String
  /// How often it happened and the first line of the text, for VoiceOver.
  private let more: [String]
  /// The topic; nil for a question of this Mac, whose asker is on its line instead.
  private let topic: String?
  /// The newest message's buttons, whether or not its question still waits.
  private let newestButtons: [PanelButton]

  /// The buttons as of `now`: a question nobody waits for any more has none.
  public func buttons(at now: Date) -> [PanelButton] {
    let expired = group.messages.first?.message.isExpiredQuestion(at: now) == true
    return expired ? [] : newestButtons
  }

  public var id: String { group.key }
  /// The message that History selects for the row.
  public var newest: MessageKey? {
    group.messages.first.map { MessageKey(topic: $0.message.topic, id: $0.message.id) }
  }

  init(_ group: MessageGroup) {
    self.group = group
    let newest = group.messages.first.map(MessageRow.init)
    let isOpen = group.state == .open
    var line = group.line
    newestButtons = group.messages.first.map(PanelButton.buttons(of:)) ?? []
    let asked = group.isOutage ? nil : newest?.question
    topic = asked == nil ? group.topic : nil
    if group.isOutage {
      title = isOpen ? "\(group.title) is down" : group.title
    } else {
      title = newest?.headline ?? group.title
      // Without a title the first line is the title already.
      if newest?.hasTitle == false { line = "" }
      if newest?.isMarkdown == true, !line.isEmpty {
        line =
          MessageBodyRenderer.lines(of: newest?.body ?? "").map(\.text).first { !$0.isEmpty } ?? ""
      }
    }
    let times = group.count > 1 ? "\(group.count) times" : ""
    more = [times, asked?.line ?? line].filter { !$0.isEmpty }
    let lead = topic.map { [PanelText.topic($0)] } ?? []
    detail = (lead + more).joined(separator: " · ")
    guard isOpen else {
      mark = .none
      return
    }
    mark = group.isOutage || group.priority >= .max ? .alarm : .open
  }

  /// The row as VoiceOver reads it: topic, title, what else it shows, age, and what its mark shows:
  /// open, and urgent for the alarm.
  public func spoken(age: String) -> String {
    let state: [String] =
      switch mark {
      case .alarm: ["urgent", "open"]
      case .open: ["open"]
      case .none: []
      }
    let lead = topic.map { [$0] } ?? []
    return (lead + [title] + more + [age] + state).joined(separator: ", ")
  }
}

/// What the panel leaves out of its rows, as a sentence.
public struct PanelLine: Sendable, Hashable, Identifiable {
  public enum Kind: Sendable, Hashable { case moreOpen, older, recovered, topics }

  public let kind: Kind
  public let text: String
  public var id: Kind { kind }
}

/// The list of the menu bar panel: what is open, then what is new, then the rest as counts.
public struct PanelContent: Sendable, Hashable {
  /// Rows in all.
  public static let rowLimit = 6
  /// Topics named in the last line; the others are added up.
  static let topicLimit = 4

  public let open: [PanelRow]
  public let fresh: [PanelRow]
  public let lines: [PanelLine]
  public let since: Date

  public var rows: [PanelRow] { open + fresh }
  /// What Clear looks at: the open groups and the new ones.
  private let clearCandidates: [MessageGroup]

  /// Something is left that Clear would take away as of `now`: a question that still waits stays.
  public func canClear(at now: Date) -> Bool {
    clearCandidates.contains { !$0.holdsOpenQuestion(at: now) }
  }

  public init(_ glance: Glance) {
    since = glance.since
    open = glance.open.prefix(Self.rowLimit).map(PanelRow.init)
    let news = glance.rest.filter { $0.isNews() }
    fresh = news.prefix(Self.rowLimit - open.count).map(PanelRow.init)
    clearCandidates = glance.open + glance.older + news

    let shown = Set(fresh.map(\.id))
    let hidden = glance.open.count - open.count
    lines = [
      hidden > 0 ? PanelLine(kind: .moreOpen, text: "\(hidden) more open") : nil,
      glance.older.isEmpty
        ? nil : PanelLine(kind: .older, text: "\(glance.older.count) older, still open"),
      Self.recovered(glance.recovered),
      Self.topics(glance.rest.filter { !shown.contains($0.key) }),
    ].compactMap { $0 }
  }

  private static func recovered(_ groups: [MessageGroup]) -> PanelLine? {
    guard let longest = groups.map(\.outageLength).max() else { return nil }
    return PanelLine(
      kind: .recovered,
      text: "\(groups.count) recovered, \(groups.count > 1 ? "longest" : "after") "
        + OutageDuration.text(longest))
  }

  /// "ci 5 · home 2": messages by topic, the busiest first.
  private static func topics(_ groups: [MessageGroup]) -> PanelLine? {
    guard !groups.isEmpty else { return nil }
    let counts = Dictionary(grouping: groups, by: \.topic)
      .mapValues { $0.reduce(0) { $0 + $1.messages.count } }
      .sorted { ($1.value, $0.key) < ($0.value, $1.key) }
    // A no-break space: the count stays on the line of its topic.
    var parts = counts.prefix(topicLimit).map { "\(PanelText.topic($0.key))\u{A0}\($0.value)" }
    let others = counts.dropFirst(topicLimit).reduce(0) { $0 + $1.value }
    if others > 0 { parts.append("\(others) more") }
    return PanelLine(kind: .topics, text: parts.joined(separator: " · "))
  }
}

/// Times as the panel writes them.
public enum PanelText {
  /// "24 min", "3 h", "2 d"; "under 1 min" below that.
  public static func duration(_ seconds: TimeInterval) -> String {
    let minutes = Int(max(seconds, 0) / 60)
    if minutes < 1 { return "under 1 min" }
    if minutes < 60 { return "\(minutes) min" }
    let hours = minutes / 60
    return hours < 24 ? "\(hours) h" : "\(hours / 24) d"
  }

  /// A long name is cut in the middle, so the text beside it keeps its room.
  public static func topic(_ name: String) -> String {
    name.count > 24 ? "\(name.prefix(13))…\(name.suffix(10))" : name
  }

  /// The age of a row.
  public static func age(of date: Date, now: Date) -> String {
    let seconds = now.timeIntervalSince(date)
    return seconds < 60 ? "now" : duration(seconds)
  }

  /// "18:04", with the weekday when that is a day or more away.
  public static func clock(_ date: Date, now: Date, calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = calendar.timeZone
    let isFar = abs(date.timeIntervalSince(now)) >= 24 * 60 * 60
    formatter.dateFormat = isFar ? "EEE H:mm" : "H:mm"
    return formatter.string(from: date)
  }
}
