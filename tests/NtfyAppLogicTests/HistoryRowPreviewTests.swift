import Foundation
import NtfyAppLogic
import NtfyCore
import Testing

@Suite struct HistoryRowPreviewTests {
  private func row(
    title: String?, body: String, click: String? = nil, isMarkdown: Bool = false
  ) -> MessageRow {
    MessageRow(
      StoredMessage(
        message: NtfyMessage(
          id: "m", topic: "alerts", time: .distantPast, title: title, body: body,
          click: click.flatMap(URL.init(string:)),
          contentType: isMarkdown ? "text/markdown" : nil)))
  }

  @Test func aTitledMessagePreviewsItsBody() {
    let titled = row(title: "Disk full", body: "line one\nline two")
    #expect(titled.hasTitle)
    #expect(titled.preview == "line one\nline two")
  }

  @Test func withoutATitleThePreviewSkipsTheFirstLineThatServesAsTitle() {
    let untitled = row(title: nil, body: "headline\n\nsecond\nthird")
    #expect(!untitled.hasTitle)
    #expect(untitled.title == "headline")
    #expect(untitled.preview == "second third")
    #expect(row(title: "  ", body: "only line").preview.isEmpty)
  }

  @Test func aHeadingThatServesAsTitleLosesItsHashesOnlyInMarkdown() {
    let markdown = row(title: nil, body: "## Head\n### Next\ntext", isMarkdown: true)
    #expect(markdown.title == "Head")
    #expect(markdown.preview == "Next text")
    let plain = row(title: nil, body: "## Head\n### Next")
    #expect(plain.title == "## Head")
    #expect(plain.preview == "### Next")
  }

  @Test func onlyOpenableClickURLsSurvive() {
    #expect(row(title: nil, body: "x", click: "https://example.com").clickURL != nil)
    #expect(row(title: nil, body: "x", click: "file:///etc/passwd").clickURL == nil)
  }
}
