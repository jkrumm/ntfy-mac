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

  private func question(
    _ text: String, detail: String? = nil, sender: String? = nil
  ) -> StoredMessage {
    StoredMessage(
      message: Question(text, detail: detail, sender: sender, timeout: 60).message(
        id: "q", at: .distantPast))
  }

  @Test func aQuestionIsHeadedByItsTextAndTheLineNamesItsAsker() {
    let asked = MessageRow(question("Deploy?", detail: "14 commits", sender: "ci"))
    #expect(asked.headline == "Deploy?")
    #expect(asked.title == "ci")
    #expect(asked.preview == "ci · 14 commits")
    #expect(asked.copyText == "ci\n\nDeploy?\n14 commits")
  }

  @Test func aQuestionWithoutFromOrDetailIsAskedByTheMac() {
    let plain = MessageRow(question("Ship?"))
    #expect(plain.headline == "Ship?")
    #expect(plain.preview == "ntfy-mac")
    let senderOnly = MessageRow(question("Ship?", sender: "ci"))
    #expect(senderOnly.preview == "ci")
    let detailOnly = MessageRow(question("Ship?", detail: "now"))
    #expect(detailOnly.preview == "ntfy-mac · now")
  }

  @Test func aQuestionInHistoryAndItsDetailAreHeadedByTheQuestion() throws {
    let stored = question("Deploy?", detail: "14 commits", sender: "ci")
    let group = try #require(
      HistoryRow.rows(of: [stored], calendar: .current, narrowed: false).first)
    #expect(group.title == "Deploy?")
    let detail = MessageDetail(stored, now: .distantPast)
    #expect(detail.title == "Deploy?")
    #expect(detail.body == "14 commits")
    #expect(detail.copyText == MessageRow(stored).copyText)
  }

  @Test func onlyOpenableClickURLsSurvive() {
    #expect(row(title: nil, body: "x", click: "https://example.com").clickURL != nil)
    #expect(row(title: nil, body: "x", click: "file:///etc/passwd").clickURL == nil)
  }
}
