import Foundation
import NtfyCore

/// One block of a message body: what the detail pane's text view draws as one run of one role.
public struct MessageBodyBlock: Equatable, Sendable {
  public enum Kind: Sendable {
    case heading, body, code
  }

  public let kind: Kind
  public let text: AttributedString
}

/// Turns a markdown message body into text the app can show. Only inline markdown is parsed, so
/// list markers become bullets and headings and fenced code become lines and blocks of their own,
/// and a link survives only when its target may be opened (`URLPolicy.openable`: http, https,
/// mailto).
public enum MessageBodyRenderer {
  /// Title and text as the detail pane's one text view draws them: what is shown, which for a plain
  /// message is also what Copy gives. A title taken from the body's first line is left out.
  public static func document(of detail: MessageDetail) -> [MessageBodyBlock] {
    let title = MessageCopy.part(detail.showsTitle ? detail.title : "")
    let text = blocks(of: MessageCopy.part(detail.body), isMarkdown: detail.isMarkdown)
    if title.isEmpty, !text.isEmpty { return text }
    // The line break of its own is the blank line between title and text.
    let heading = title.isEmpty ? detail.title : title + (text.isEmpty ? "" : "\n")
    return [MessageBodyBlock(kind: .heading, text: AttributedString(heading))] + text
  }

  /// The body as blocks. A plain one is a single block, exactly as it was sent.
  public static func blocks(of body: String, isMarkdown: Bool) -> [MessageBodyBlock] {
    guard isMarkdown else {
      return body.isEmpty ? [] : [MessageBodyBlock(kind: .body, text: AttributedString(body))]
    }
    var result: [MessageBodyBlock] = []
    var run: [Substring] = []
    var isCode = false
    func close() {
      // The gap between two blocks is the view's; a fenced block keeps its lines as they are.
      if !isCode {
        let blank = { (line: Substring) in line.allSatisfy(\.isWhitespace) }
        run = Array(run.drop(while: blank).reversed().drop(while: blank).reversed())
      }
      let text = run.joined(separator: "\n")
      run = []
      guard !text.isEmpty else { return }
      result.append(
        MessageBodyBlock(
          kind: isCode ? .code : .body, text: isCode ? AttributedString(text) : parse(text)))
    }
    for line in classified(body) {
      switch line.kind {
      case .text, .code: run.append(line.text)
      case .fence:
        close()
        isCode.toggle()
      case .heading:
        close()
        result.append(MessageBodyBlock(kind: .heading, text: parse(String(line.text))))
      }
    }
    close()
    return result
  }

  private enum LineKind {
    case text, heading, fence, code
  }

  /// The body's lines, each with what it is; a heading comes without its marker. A fence is three
  /// or more backticks with no further one on its line, and closes with at least as many.
  private static func classified(_ body: String) -> [(text: Substring, kind: LineKind)] {
    var fence: Substring?
    return body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
      let content = line.drop { $0 == " " || $0 == "\t" }
      let ticks = content.prefix { $0 == "`" }
      let rest = content.dropFirst(ticks.count)
      if let open = fence {
        guard ticks.count >= open.count, rest.allSatisfy(\.isWhitespace) else {
          return (line, .code)
        }
        fence = nil
        return (line, .fence)
      }
      if ticks.count >= 3, !rest.contains("`") {
        fence = ticks
        return (line, .fence)
      }
      let level = line.prefix { $0 == "#" }.count
      let text = line.dropFirst(level).drop { $0 == " " }
      let isHeading =
        (1...6).contains(level) && line.dropFirst(level).first == " " && !text.isEmpty
      return isHeading ? (text, .heading) : (line, .text)
    }
  }

  /// The styled body; the plain string when the markdown does not parse.
  public static func render(_ body: String) -> AttributedString {
    // A heading is parsed on its own, so it can be made bold without adding asterisks.
    var segments: [(lines: [String], isHeading: Bool)] = []
    for line in lines(of: body) {
      if !line.isHeading, segments.last?.isHeading == false {
        segments[segments.count - 1].lines.append(line.text)
      } else {
        segments.append(([line.text], line.isHeading))
      }
    }
    var result = AttributedString()
    for (index, segment) in segments.enumerated() {
      var part = parse(segment.lines.joined(separator: "\n"))
      if segment.isHeading { embolden(&part) }
      if index > 0 { result += AttributedString("\n") }
      result += part
    }
    return result
  }

  /// The body's lines. A heading (one to six `#` and a space, outside a ``` block) comes without
  /// its marker.
  static func lines(of body: String) -> [(text: String, isHeading: Bool)] {
    classified(body).map { (String($0.text), $0.kind == .heading) }
  }

  private static func embolden(_ text: inout AttributedString) {
    for run in text.runs {
      var intent = run.inlinePresentationIntent ?? []
      intent.insert(.stronglyEmphasized)
      text[run.range].inlinePresentationIntent = intent
    }
  }

  private static func parse(_ body: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .inlineOnlyPreservingWhitespace)
    guard
      let parsed = try? AttributedString(markdown: normaliseListMarkers(body), options: options)
    else { return AttributedString(body) }
    return strippingUnsafeLinks(parsed)
  }

  /// `-`, `*` and `+` followed by a space at the start of a line (after any indent) become `•`.
  static func normaliseListMarkers(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false)
      .map(bulleted)
      .joined(separator: "\n")
  }

  /// The text without the `link` attribute on every run whose URL is not openable.
  static func strippingUnsafeLinks(_ text: AttributedString) -> AttributedString {
    var result = text
    let unsafe = text.runs.compactMap { run -> Range<AttributedString.Index>? in
      guard let url = run.link, URLPolicy.openable(url) == nil else { return nil }
      return run.range
    }
    for range in unsafe { result[range].link = nil }
    return result
  }

  private static func bulleted(_ line: Substring) -> String {
    let indent = line.prefix { $0 == " " || $0 == "\t" }
    let rest = line.dropFirst(indent.count)
    guard let marker = rest.first, "-*+".contains(marker), rest.dropFirst().first == " " else {
      return String(line)
    }
    return indent + "•" + rest.dropFirst()
  }
}
