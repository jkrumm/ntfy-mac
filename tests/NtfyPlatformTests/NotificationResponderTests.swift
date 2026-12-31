import NtfyCore
import Testing
import UserNotifications

@testable import NtfyPlatform

@Suite struct NotificationResponderTests {
  private let info: [AnyHashable: Any] = ["topic": "alerts", "id": "abc"]
  private let ref = MessageRef(topic: "alerts", id: "abc")

  private actor Clicks {
    var digests: [[MessageRef]] = []
    var summaries = 0
    func digest(_ messages: [MessageRef]) { digests.append(messages) }
    func summary() { summaries += 1 }
  }

  @Test func aDigestClickCarriesItsMessagesAndOtherSummariesDoNot() async {
    let clicks = Clicks()
    let responder = NotificationResponder(
      handler: { _ in }, onSummary: { await clicks.summary() },
      onDigest: { await clicks.digest($0) })
    let identifier = UserNotificationMapper.summaryPrefix + "x"
    let digest = UserNotificationMapper.userInfo(forDigest: [ref])
    await responder.receive(
      actionIdentifier: UNNotificationDefaultActionIdentifier, requestIdentifier: identifier,
      userInfo: digest)
    #expect(await clicks.digests == [[ref]])
    #expect(await clicks.summaries == 0)
    await responder.receive(
      actionIdentifier: UNNotificationDismissActionIdentifier, requestIdentifier: identifier,
      userInfo: digest)
    await responder.receive(
      actionIdentifier: UNNotificationDefaultActionIdentifier, requestIdentifier: identifier,
      userInfo: [:])
    #expect(await clicks.digests.count == 1)
    #expect(await clicks.summaries == 1)
  }

  @Test func defaultActionIsTheBody() {
    let response = NotificationResponder.response(
      actionIdentifier: UNNotificationDefaultActionIdentifier, userInfo: info)
    #expect(response == NotificationResponse(ref: ref, kind: .body))
  }

  @Test func dismissActionIsNoResponse() {
    #expect(
      NotificationResponder.response(
        actionIdentifier: UNNotificationDismissActionIdentifier, userInfo: info) == nil)
  }

  @Test func anythingElseIsAButton() {
    let response = NotificationResponder.response(actionIdentifier: "acknowledge", userInfo: info)
    #expect(response == NotificationResponse(ref: ref, kind: .button(id: "acknowledge")))
  }

  @Test func malformedUserInfoIsIgnored() {
    for bad: [AnyHashable: Any] in [[:], ["topic": "alerts"], ["topic": 1, "id": 2]] {
      #expect(NotificationResponder.response(actionIdentifier: "x", userInfo: bad) == nil)
    }
  }

  @Test func onlyABodyClickOnASummaryOpensTheHistory() {
    let summary = UserNotificationMapper.summaryPrefix + "1234"
    #expect(
      NotificationResponder.isSummaryClick(
        actionIdentifier: UNNotificationDefaultActionIdentifier, requestIdentifier: summary))
    #expect(
      !NotificationResponder.isSummaryClick(
        actionIdentifier: UNNotificationDismissActionIdentifier, requestIdentifier: summary))
    #expect(
      !NotificationResponder.isSummaryClick(
        actionIdentifier: UNNotificationDefaultActionIdentifier, requestIdentifier: "alerts/one"))
  }
}
