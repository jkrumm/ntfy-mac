import Foundation
import NtfyCore

/// Turns a markdown message body into text the detail pane can show. `Text` renders inline
/// markdown only, so list markers become bullets and headings become bold lines here, and a link
/// survives only when its target may be opened (`URLPolicy.openable`: http, https, mailto).
public enum MessageBodyRenderer {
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
    var isFenced = false
    return body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
      if line.drop(while: { $0 == " " || $0 == "\t" }).hasPrefix("```") { isFenced.toggle() }
      let level = line.prefix { $0 == "#" }.count
      let rest = line.dropFirst(level)
      let text = rest.drop { $0 == " " }
      guard !isFenced, (1...6).contains(level), rest.first == " ", !text.isEmpty else {
        return (String(line), false)
      }
      return (String(text), true)
    }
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
