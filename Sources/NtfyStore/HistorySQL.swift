import Foundation
import GRDB
import NtfyCore

/// Builds the `SELECT` shared by every read: the newest, non-withdrawn row per sequence.
struct HistorySelect: Sendable {
  private static let visible = """
    m.withdrawn_at IS NULL AND NOT EXISTS (
      SELECT 1 FROM message n
      WHERE n.server = m.server AND n.topic = m.topic AND n.sequence_id = m.sequence_id
        AND (n.time > m.time OR (n.time = m.time AND n.pk > m.pk)))
    """

  private var join = ""
  private var conditions = ["m.server = ?", Self.visible]
  private var arguments: [any DatabaseValueConvertible & Sendable]
  private var tail = ""

  init(server: String) {
    arguments = [server]
  }

  mutating func and(_ condition: String, _ values: any DatabaseValueConvertible & Sendable...) {
    conditions.append(condition)
    arguments.append(contentsOf: values)
  }

  /// `condition` has one `?` per value; for a list whose length is not known at compile time.
  mutating func and(_ condition: String, values: [any DatabaseValueConvertible & Sendable]) {
    conditions.append(condition)
    arguments.append(contentsOf: values)
  }

  mutating func excluding(_ topics: Set<String>) {
    guard !topics.isEmpty else { return }
    let names = topics.sorted()
    let marks = names.map { _ in "?" }.joined(separator: ", ")
    and("m.topic NOT IN (\(marks))", values: names)
  }

  /// One JSON parameter for the whole list: a chain of ORs would pass SQLite's depth limit at
  /// 1,000 messages, and a parameter per value its variable limit at 16,000.
  mutating func among(_ messages: [MessageRef]) {
    let pairs = messages.map { [$0.topic, $0.id] }
    // swiftlint:disable:next silent_write - an array of strings always encodes
    let json = (try? JSONEncoder().encode(pairs)).flatMap { String(bytes: $0, encoding: .utf8) }
    and(
      "(m.topic, m.id) IN (SELECT value ->> 0, value ->> 1 FROM json_each(?))", json ?? "[]")
  }

  mutating func matching(_ pattern: FTS5Pattern) {
    join = "JOIN message_ft ON message_ft.rowid = m.pk"
    and("message_ft MATCH ?", pattern)
  }

  private static let anchorRow =
    "SELECT a.pk FROM message a WHERE a.server = ? AND a.topic = ? AND a.id = ?"

  /// Older than the anchor. An anchor that is gone keeps every row of its time, so none is skipped.
  mutating func after(_ position: HistoryPosition, server: String) {
    and(
      "(m.time < ? OR (m.time = ? AND m.pk < COALESCE((\(Self.anchorRow)), 9223372036854775807)))",
      position.time, position.time, server, position.topic, position.id)
  }

  /// The anchor and everything newer, with the same rule for an anchor that is gone.
  mutating func through(_ position: HistoryPosition, server: String) {
    and(
      "(m.time > ? OR (m.time = ? AND m.pk >= COALESCE((\(Self.anchorRow)), 0)))",
      position.time, position.time, server, position.topic, position.id)
  }

  /// `order` is trusted SQL, never user input.
  mutating func ordered(_ order: String, limit: Int? = nil, offset: Int = 0) {
    tail = "ORDER BY \(order)"
    guard let limit else { return }
    tail += " LIMIT \(max(limit, 0)) OFFSET \(max(offset, 0))"
  }

  func count(_ database: Database) throws -> Int {
    let sql =
      "SELECT COUNT(*) FROM message m \(join) WHERE \(conditions.joined(separator: " AND "))"
    return try Int.fetchOne(database, sql: sql, arguments: StatementArguments(arguments)) ?? 0
  }

  func topics(_ database: Database) throws -> [TopicSummary] {
    let sql = """
      SELECT m.topic AS topic, COUNT(*) AS total, SUM(m.read_at IS NULL) AS unread,
        MAX(m.time) AS newest
      FROM message m \(join) WHERE \(conditions.joined(separator: " AND "))
      GROUP BY m.topic ORDER BY newest DESC, m.topic ASC
      """
    return try Row.fetchAll(database, sql: sql, arguments: StatementArguments(arguments)).map {
      TopicSummary(
        topic: $0["topic"], total: $0["total"], unread: $0["unread"], newest: $0["newest"])
    }
  }

  func marks(_ database: Database) throws -> [HistoryMark] {
    let sql = """
      SELECT m.topic, m.id, m.time, m.read_at, m.acked_at, m.remind_at
      FROM message m \(join) WHERE \(conditions.joined(separator: " AND ")) \(tail)
      """
    return try Row.fetchAll(database, sql: sql, arguments: StatementArguments(arguments)).map {
      HistoryMark(
        position: HistoryPosition(time: $0["time"], topic: $0["topic"], id: $0["id"]),
        readAt: $0["read_at"], ackedAt: $0["acked_at"], remindAt: $0["remind_at"])
    }
  }

  func countsByTopic(_ database: Database) throws -> [String: Int] {
    let sql = """
      SELECT m.topic AS topic, COUNT(*) AS total
      FROM message m \(join) WHERE \(conditions.joined(separator: " AND "))
      GROUP BY m.topic
      """
    let rows = try Row.fetchAll(database, sql: sql, arguments: StatementArguments(arguments))
    return Dictionary(uniqueKeysWithValues: rows.map { ($0["topic"], $0["total"]) })
  }

  func fetch(_ database: Database) throws -> [MessageRecord] {
    let sql =
      "SELECT m.* FROM message m \(join) WHERE \(conditions.joined(separator: " AND ")) \(tail)"
    return try MessageRecord.fetchAll(database, sql: sql, arguments: StatementArguments(arguments))
  }
}

extension HistoryQuery {
  /// The select for these filters, or `nil` when the text yields no searchable word.
  func select(server: String, paged: Bool = true) -> HistorySelect? {
    var select = HistorySelect(server: server)
    if let topic { select.and("m.topic = ?", topic) }
    select.excluding(excludingTopics)
    if let only { select.among(only) }
    if unreadOnly { select.and("m.read_at IS NULL") }
    if let unacknowledgedFrom {
      select.and("m.acked_at IS NULL")
      select.and("m.priority >= ?", unacknowledgedFrom.rawValue)
    }
    if let minPriority { select.and("m.priority >= ?", minPriority.rawValue) }
    if let since { select.and("m.time >= ?", since) }
    if let until { select.and("m.time <= ?", until) }
    if let text {
      guard let pattern = FTS5Pattern(matchingAllPrefixesIn: text) else { return nil }
      select.matching(pattern)
    }
    if paged { select.ordered("m.time DESC, m.pk DESC", limit: limit, offset: offset) }
    return select
  }
}
