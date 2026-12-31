import Foundation
import NtfyAppLogic
import NtfyCore
import Testing

@Suite struct MessageDetailTests {
  private let now = Date(timeIntervalSince1970: 1_700_000_000)

  private func detail(
    click: String? = nil, actions: [MessageAction] = [], attachment: MessageAttachment? = nil
  ) -> MessageDetail {
    let message = NtfyMessage(
      id: "m", topic: "alerts", time: now, body: "body", click: click.flatMap { URL(string: $0) },
      attachment: attachment, actions: actions)
    return MessageDetail(StoredMessage(message: message), now: now)
  }

  private func question(
    expiresIn: TimeInterval, answer: String? = nil, isAcknowledged: Bool = false
  ) throws -> MessageDetail {
    let message = NtfyMessage(
      id: "q", topic: "local", time: now, body: "Go?",
      actions: ["Yes", "No"].map { MessageAction(kind: .answer, label: $0) },
      expires: now.addingTimeInterval(expiresIn))
    let ackedAt = isAcknowledged ? now : nil
    return MessageDetail(
      StoredMessage(message: message, ackedAt: ackedAt), answer: answer, now: now)
  }

  @Test func theOptionsOfAQuestionAreNoSendersActions() throws {
    let detail = try question(expiresIn: 60)
    #expect(detail.actions.isEmpty)
    guard case .open(let options) = try #require(detail.question).status(at: now) else {
      Issue.record("not open")
      return
    }
    #expect(options.map(\.label) == ["Yes", "No"])
    #expect(options.map(\.canRun) == [true, true])
  }

  @Test func anAnsweredOrExpiredQuestionHasNoButtons() throws {
    let answered = try question(expiresIn: 60, answer: "Yes", isAcknowledged: true)
    #expect(answered.question?.status(at: now) == .answered("Yes"))
    #expect(answered.actions.isEmpty)
    let expired = try question(expiresIn: 0)
    #expect(expired.question?.status(at: now) == .closed)
    #expect(expired.actions.isEmpty)
    let done = try question(expiresIn: 60, isAcknowledged: true)
    #expect(done.question?.status(at: now) == .closed)
  }

  @Test(arguments: [
    "javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi", "ftp://example.com/a",
    "https:///nohost",
  ])
  func unsafeClickAndActionURLsComeOutNil(url: String) {
    let action = MessageAction(kind: .view, label: "Open", url: URL(string: url))
    let result = detail(click: url, actions: [action])
    #expect(result.clickURL == nil)
    #expect(result.actions.first?.url == nil)
  }

  @Test(arguments: ["https://example.com/a", "http://example.com/a", "mailto:me@example.com"])
  func openableClickAndActionURLsSurvive(url: String) {
    let action = MessageAction(kind: .view, label: "Open", url: URL(string: url))
    let result = detail(click: url, actions: [action])
    #expect(result.clickURL?.absoluteString == url)
    #expect(result.actions.first?.url?.absoluteString == url)
  }

  @Test func anAttachmentIsExpiredExactlyAtItsExpiryTime() throws {
    func expired(after offset: TimeInterval) throws -> Bool {
      let attachment = MessageAttachment(
        url: URL(fileURLWithPath: "/f.pdf"), expires: now.addingTimeInterval(offset))
      return try #require(detail(attachment: attachment).attachment).isExpired
    }
    #expect(try expired(after: 1) == false)
    #expect(try expired(after: 0))
    #expect(try expired(after: -1))
  }

  @Test func anAttachmentWithoutExpiryNeverExpires() throws {
    let attachment = MessageAttachment(url: URL(fileURLWithPath: "/x"))
    #expect(try !#require(detail(attachment: attachment).attachment).isExpired)
  }
}
