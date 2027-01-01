import Foundation
import NtfyCore
import Testing

@testable import NtfyAppLogic

@Suite struct MessageBodyBlockTests {
  private func blocks(_ body: String, isMarkdown: Bool = true) -> [String] {
    MessageBodyRenderer.blocks(of: body, isMarkdown: isMarkdown).map {
      "\($0.kind): \(String($0.text.characters))"
    }
  }

  @Test func aPlainBodyIsOneBlockAsItWasSent() {
    let body = "  # not a heading\n* a star is a star *\n```\n"
    #expect(blocks(body, isMarkdown: false) == ["body: \(body)"])
    #expect(blocks("", isMarkdown: false) == [])
  }

  @Test func headingsAndFencedCodeAreBlocksOfTheirOwn() {
    let body = "intro\n\n## Step\n- one\n\n```sh\n# kept\n\n- as is\n```\nafter"
    #expect(
      blocks(body) == [
        "body: intro", "heading: Step", "body: • one", "code: # kept\n\n- as is", "body: after",
      ])
  }

  @Test func anOpenFenceRunsToTheEnd() {
    #expect(blocks("a\n```\nb") == ["body: a", "code: b"])
  }

  @Test func inlineCodeAtTheStartOfALineOpensNoBlock() {
    #expect(blocks("```x``` is code\n# head") == ["body: x is code", "heading: head"])
  }

  @Test(
    arguments: [
      ("Disk full", "   /var is at 99%\n"), (nil, "headline\nsecond"), ("Done", ""), ("  ", "only"),
    ] as [(String?, String)])
  func selectingAllCopiesWhatCopyDoes(title: String?, body: String) {
    let message = NtfyMessage(
      id: "m", topic: "alerts", time: .distantPast, title: title, body: body)
    let detail = MessageDetail(StoredMessage(message: message), now: .distantPast)
    // The text view puts each block on a line of its own.
    let selected = MessageBodyRenderer.document(of: detail).map { String($0.text.characters) }
    #expect(selected.joined(separator: "\n") == detail.copyText)
  }

  @Test func aQuestionWithoutATitleKeepsItsFirstLine() {
    let message = NtfyMessage(
      id: "q", topic: "decisions", time: .distantPast, body: "Deploy now?\nThe backup is done.",
      actions: [MessageAction(kind: .answer, label: "Yes")])
    let detail = MessageDetail(StoredMessage(message: message), now: .distantPast)
    let shown = MessageBodyRenderer.document(of: detail).map { String($0.text.characters) }
    #expect(shown == ["Deploy now?\n", "The backup is done."])
  }

  @Test func thePreviewLinesReadFencesAsTheBlocksDo() {
    let lines = MessageBodyRenderer.lines(of: "```x``` note\n# Title")
    #expect(lines.map(\.text) == ["```x``` note", "Title"])
  }

  @Test func theTextSizeHasFiveStepsAndIsKept() throws {
    let name = "ntfy-mac-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(MessageTextSize(defaults: defaults) == .actual)
    var size = MessageTextSize.actual.smaller
    var scales = [size.scale]
    for _ in 0..<5 {
      size = size.bigger
      scales.append(size.scale)
    }
    #expect(size == .largest)
    #expect(Set(scales).count == 5)
    size.save(to: defaults)
    #expect(MessageTextSize(defaults: defaults) == .largest)
  }
}
