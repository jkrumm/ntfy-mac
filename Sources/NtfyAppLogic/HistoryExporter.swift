import Foundation
import NtfyCore

public enum ExportFormat: String, Sendable, CaseIterable, Hashable {
  case json
  case csv

  public var fileExtension: String { rawValue }
}

/// An export ready to be written to the file the user picked.
public struct HistoryExport: Sendable, Hashable {
  public let data: Data
  public let suggestedFileName: String
  public let format: ExportFormat
}

/// Turns messages into a JSON or CSV file. Pure: no I/O, the same input always gives the same
/// bytes.
///
/// The JSON objects are the `MessageView` that `ntfy-mac ls --json` prints.
public enum HistoryExporter {
  public static let csvHeader = [
    "topic", "id", "time", "title", "message", "priority", "tags", "read", "acknowledged", "click",
    "attachment",
  ]

  /// `scope` is the topic the messages belong to, nil for all of them; it names the file.
  public static func export(
    _ messages: [StoredMessage], as format: ExportFormat, scope: String?, now: Date
  ) throws(NtfyError) -> HistoryExport {
    let data = try format == .json ? json(messages) : csv(messages)
    let stamp = now.formatted(Date.ISO8601FormatStyle()).filter { $0 != "-" && $0 != ":" }
    return HistoryExport(
      data: data, suggestedFileName: "ntfy-\(scope ?? "all")-\(stamp).\(format.fileExtension)",
      format: format)
  }

  /// An array of objects with sorted keys and ISO 8601 times; absent values are `null`.
  public static func json(_ messages: [StoredMessage]) throws(NtfyError) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    do {
      return try encoder.encode(messages.map(MessageView.init))
    } catch {
      throw .storage("The export could not be encoded: \(error)")
    }
  }

  /// RFC 4180: a header row, CRLF after every record, fields with a comma, quote or line break
  /// quoted. A text cell that a spreadsheet would run as a formula gets a leading `'`.
  public static func csv(_ messages: [StoredMessage]) -> Data {
    var lines = [csvHeader.joined(separator: ",")]
    for stored in messages {
      let message = stored.message
      let cells = [
        defused(message.topic), defused(message.id), message.time.formatted(.iso8601),
        defused(message.title ?? ""), defused(message.body), String(message.priority.rawValue),
        defused(message.tags.joined(separator: " ")), String(stored.isRead),
        String(stored.isAcknowledged), defused(message.click?.absoluteString ?? ""),
        defused(message.attachment?.url.absoluteString ?? ""),
      ]
      lines.append(cells.map(quoted).joined(separator: ","))
    }
    return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
  }

  private static let formulaStarts: Set<Character> = ["=", "+", "-", "@", "\t", "\r"]

  static func defused(_ cell: String) -> String {
    guard let first = cell.first, formulaStarts.contains(first) else { return cell }
    return "'" + cell
  }

  private static func quoted(_ cell: String) -> String {
    guard cell.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return cell }
    return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
}
