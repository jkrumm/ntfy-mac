import Foundation
import Testing

@testable import NtfyCore

@Suite struct GlanceTests {
  private let now = Date(timeIntervalSince1970: 1_700_000_000)
  private let hour: TimeInterval = 3600

  private func stored(
    _ id: String, topic: String = "alerts", title: String? = nil, body: String = "body",
    priority: Int = 3, hoursAgo: Double = 1, read: Bool = false, acked: Bool = false,
    actions: [MessageAction] = []
  ) -> StoredMessage {
    StoredMessage(
      message: NtfyMessage(
        id: id, topic: topic, time: now.addingTimeInterval(-hoursAgo * hour), title: title,
        body: body, priority: Priority(clamping: priority), actions: actions),
      readAt: read ? now : nil, ackedAt: acked ? now : nil)
  }

  private func down(
    _ id: String, _ monitor: String = "shop", priority: Int = 5, hoursAgo: Double,
    acked: Bool = false
  ) -> StoredMessage {
    stored(
      id, title: "\(monitor) Down [Uptime-Kuma]", body: "timeout", priority: priority,
      hoursAgo: hoursAgo, acked: acked)
  }

  private func up(_ id: String, _ monitor: String = "shop", hoursAgo: Double) -> StoredMessage {
    stored(id, title: "\(monitor) Up [Uptime-Kuma]", body: "200 OK", hoursAgo: hoursAgo)
  }

  private func glance(
    _ messages: [StoredMessage], config: Config = Config(), sinceHours: Double = 24
  ) -> Glance {
    Glance.make(
      messages, config: config, since: now.addingTimeInterval(-sinceHours * hour), now: now)
  }

  @Test func twoQuestionsWithTheSameWordsAreTwo() {
    let options = [MessageAction(kind: .answer, label: "Yes")]
    let result = glance(
      ["q1", "q2"].map { stored($0, title: "CI", body: "Deploy?", priority: 4, actions: options) })
    #expect(result.open.count == 2)
  }

  // MARK: Outages

  @Test func downThenUpIsRecovered() throws {
    let result = glance([up("u", hoursAgo: 1), down("d2", hoursAgo: 2), down("d1", hoursAgo: 3)])
    #expect(result.open.isEmpty)
    #expect(result.rest.isEmpty)
    let group = try #require(result.recovered.first)
    #expect(group.title == "shop")
    #expect(group.count == 2)
    #expect(group.line == "200 OK")
    #expect(group.priority == .max)
    #expect(group.messages.map(\.message.id) == ["u", "d2", "d1"])
    #expect(result.verdict == "Nothing needs you")
  }

  @Test func theUpOfAnotherMonitorLeavesItOpenAndFirst() {
    let result = glance([
      stored("ask", title: "Approve", priority: 4, hoursAgo: 0.5), up("u", "blog", hoursAgo: 1),
      down("d", hoursAgo: 2),
    ])
    #expect(result.open.map(\.title) == ["shop", "Approve"])
    #expect(result.rest.map(\.title) == ["blog"])
    #expect(result.rest.map(\.count) == [1])
    #expect(result.verdict == "2 open")
  }

  @Test func theSameMonitorOnAnotherTopicIsAnotherOutage() {
    let other = stored("u", topic: "other", title: "shop Up [Uptime-Kuma]")
    #expect(glance([other, down("d", hoursAgo: 2)]).open.count == 1)
  }

  @Test func theOrderDecidesWithinOneSecond() {
    #expect(glance([up("u", hoursAgo: 1), down("d", hoursAgo: 1)]).recovered.count == 1)
    #expect(glance([down("d", hoursAgo: 1), up("u", hoursAgo: 1)]).open.count == 1)
  }

  @Test func downAgainIsNotRecovered() {
    let earlier = [up("u", hoursAgo: 2), down("d1", hoursAgo: 3)]
    #expect(glance([down("d2", hoursAgo: 1)] + earlier).open.map(\.count) == [2])
    let done = glance([down("d2", hoursAgo: 1, acked: true)] + earlier)
    #expect(done.open.isEmpty)
    #expect(done.recovered.isEmpty)
    #expect(done.rest.count == 1)
  }

  @Test func onlyTheNewestDownDecides() {
    let result = glance([down("d2", hoursAgo: 1, acked: true), down("d1", hoursAgo: 2)])
    #expect(result.open.isEmpty)
    #expect(glance([down("d", priority: 3, hoursAgo: 1)]).open.isEmpty)
  }

  @Test func aRecoveryPairsWithADownBeforeTheWindow() {
    let messages = [up("u", hoursAgo: 1), down("d", hoursAgo: 50)]
    #expect(glance(messages, sinceHours: 2).recovered.count == 1)
    let earlier = glance([up("u", hoursAgo: 3), down("d", hoursAgo: 50)], sinceHours: 2)
    #expect(earlier.recovered.isEmpty)
    #expect(earlier.open.isEmpty)
    #expect(earlier.rest.isEmpty)
  }

  @Test func aWordThatOnlyEndsLikeAStateIsNoOutage() {
    let result = glance([stored("m", title: "BackUp [Uptime-Kuma]")])
    #expect(result.rest.map(\.title) == ["BackUp [Uptime-Kuma]"])
  }

  // MARK: Groups

  @Test func threeEqualAsksAreOneGroup() throws {
    let approve = MessageAction(kind: .http, label: "Approve")
    let result = glance([
      stored("a3", title: "Deploy?", priority: 4, hoursAgo: 1, actions: [approve]),
      stored("a2", title: "Deploy?", priority: 5, hoursAgo: 2),
      stored("a1", title: "Deploy?", priority: 4, hoursAgo: 3),
    ])
    let group = try #require(result.open.first)
    #expect(result.open.count == 1)
    #expect(group.count == 3)
    #expect(group.priority == .max)
    #expect(group.actions == [approve])
    #expect(group.first == now.addingTimeInterval(-3 * hour))
    #expect(group.last == now.addingTimeInterval(-hour))
  }

  @Test func numbersDoNotSplitAGroup() {
    let titles = glance([
      stored("b2", title: "Build 10"), stored("b1", title: "Build 9", hoursAgo: 2),
    ])
    #expect(titles.rest.map(\.count) == [2])
    #expect(titles.rest.map(\.title) == ["Build 10"])
    let lines = glance([
      stored("b2", body: "\n Build 10 passed\nx"), stored("b1", body: "Build 9 passed\ny"),
    ])
    #expect(lines.rest.map(\.count) == [2])
    #expect(lines.rest.map(\.line) == ["Build 10 passed"])
    #expect(lines.rest.map(\.title) == ["alerts"])
  }

  @Test func onlyTheStartOfALongLineCounts() {
    let start = String(repeating: "x", count: 60)
    #expect(
      glance([stored("a", body: start + "one"), stored("b", body: start + "two")]).rest.count == 1)
    #expect(glance([stored("a", body: "one"), stored("b", body: "two")]).rest.count == 2)
  }

  @Test func restIsBuiltFromTheWindowOnly() {
    let result = glance([stored("n"), stored("o", priority: 5, hoursAgo: 30, acked: true)])
    #expect(result.rest.map(\.count) == [1])
    #expect(result.rest.map(\.priority) == [.default])
  }

  @Test func theVerdictCountsUnreadGroupsFromPriorityThree() {
    let result = glance([
      stored("a", title: "One"), stored("b", title: "Two", read: true),
      stored("c", title: "Three", priority: 2),
    ])
    #expect(result.rest.count == 3)
    #expect(result.newCount == 1)
    #expect(result.verdict == "Nothing needs you, 1 new")
  }

  @Test func anOldAskIsOlderUntilItRepeats() {
    let old = stored("o", title: "Approve", priority: 4, hoursAgo: 30)
    let result = glance([old])
    #expect(result.open.isEmpty)
    #expect(result.older.map(\.title) == ["Approve"])
    #expect(result.verdict == "Nothing needs you")
    let repeated = glance([stored("n", title: "Approve", priority: 4), old])
    #expect(repeated.open.map(\.count) == [2])
    #expect(repeated.older.isEmpty)
  }

  @Test func aMutedOneIsNowhere() {
    let config = Config(topicSettings: ["alerts": TopicSettings(mute: true)])
    let result = glance(
      [
        up("u", "blog", hoursAgo: 1), down("e", "blog", hoursAgo: 2), down("d", hoursAgo: 2),
        stored("o", priority: 5, hoursAgo: 30), stored("r"),
      ], config: config)
    #expect(result.open + result.older + result.recovered + result.rest == [])
  }
}
