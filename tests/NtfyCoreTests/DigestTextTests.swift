import Foundation
import NtfyCore
import Testing

private let now = Date(timeIntervalSince1970: 1_700_000_000)

private func stored(
  _ topic: String, _ id: String, priority: Int = 3, acknowledged: Bool = false
) -> StoredMessage {
  StoredMessage(
    message: NtfyMessage(
      id: id, topic: topic, time: now, body: "b", priority: Priority(clamping: priority)),
    ackedAt: acknowledged ? now : nil, notifiedAt: now)
}

private let utc: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  return calendar
}()

/// 13:10 UTC.
private let since = Date(timeIntervalSince1970: 1_700_000_000 - 32_600)

private func message(
  _ title: String, minute: Double, topic: String = "alerts", priority: Int = 3
) -> StoredMessage {
  let time = since.addingTimeInterval(minute * 60)
  return StoredMessage(
    message: NtfyMessage(
      id: "\(title)@\(minute)", topic: topic, time: time, title: title, body: "b",
      priority: Priority(clamping: priority)),
    notifiedAt: time)
}

private func down(_ monitor: String, minute: Double) -> StoredMessage {
  message("\(monitor) Down [Uptime-Kuma]", minute: minute, priority: 4)
}

private func up(_ monitor: String, minute: Double) -> StoredMessage {
  message("\(monitor) Up [Uptime-Kuma]", minute: minute)
}

private func repeated(_ title: String, _ times: Int) -> [StoredMessage] {
  (0..<times).map { message(title, minute: 1 + Double($0) / 100, topic: "ci") }
}

private func digest(_ messages: [StoredMessage], count: Int) -> String {
  let newestFirst = messages.sorted { $0.message.time > $1.message.time }
  let glance = Glance.make(
    newestFirst, config: Config(), since: since, now: since.addingTimeInterval(3600))
  return AwayDigest(count: count, glance: glance, calendar: utc).text
}

@Suite struct DigestTextTests {
  @Test func theFactsComeInTheirLines() {
    let messages =
      [down("Web", minute: 5), down("Database", minute: 20), up("Database", minute: 31)]
      + repeated("Build finished", 45) + repeated("Backup done", 3) + repeated("Deploy", 2)
      + repeated("Mail", 4) + repeated("One", 1) + repeated("Two", 1) + repeated("Three", 1)
    #expect(
      digest(messages, count: 53) == """
        1 open · 1 recovered · 53 messages since 13:10
        Open: Web (alerts, 13:15)
        Recovered: Database, down 11 min
        Also: Build finished 45 · Mail 4 · Backup done 3 · Deploy 2 · +3 more
        """)
  }

  @Test func onlyThreeOpenAreNamedAndOlderOnesAreCounted() {
    let messages =
      (1...5).map { down("M\($0)", minute: Double($0)) } + [down("Old", minute: -2 * 24 * 60)]
    #expect(
      digest(messages, count: 5) == """
        5 open · 5 messages since 13:10
        Open: M5 (alerts, 13:15)
        Open: M4 (alerts, 13:14)
        Open: M3 (alerts, 13:13)
        +2 more
        1 older open
        """)
  }

  @Test func aDownTwoDaysBeforeWithItsUpInTheWindowIsRecovered() {
    let messages = [
      down("Web", minute: -2 * 24 * 60), down("Web", minute: -60), up("Web", minute: 0),
    ]
    #expect(
      digest(messages, count: 1) == """
        1 recovered · 1 message since 13:10
        Recovered: Web, down 2 d
        """)
  }

  @Test func anEmptyPartLeavesItsLineOut() {
    #expect(
      digest(repeated("Build finished", 3), count: 3) == """
        3 messages since 13:10
        Also: Build finished 3
        """)
  }

  @Test func thePromptKeepsTheNewestEntriesAndCutsLongBodies() {
    let long = String(repeating: "x", count: 900)
    let entries = (0..<250).map {
      DigestEntry(
        topic: "t", priority: 3, time: now, title: nil, body: $0 == 0 ? long : "m\($0)",
        acknowledged: true)
    }
    let content = SummaryPrompt.content(for: entries)
    #expect(content.split(separator: "\n").count == 1 + SummaryPrompt.entryLimit)
    #expect(!content.contains(String(repeating: "x", count: 501)))
    #expect(content.contains(String(repeating: "x", count: 500)))
    #expect(content.contains("m199"))
    #expect(!content.contains("m200"))
  }

  @Test func theEntryNamesTopicPriorityAndAcknowledgement() {
    let entry = DigestEntry(
      topic: "ci", priority: 5, time: now, title: "Build failed", body: "main is red")
    let content = SummaryPrompt.content(for: [entry])
    #expect(content.contains("topic=ci priority=5 unacknowledged Build failed: main is red"))
  }
}
