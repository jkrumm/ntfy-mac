import Foundation
import NtfyCore
import NtfyTesting
import Testing

@Suite struct GlanceLoadTests {
  private let now = Date(timeIntervalSince1970: 1_700_000_000)
  private let hour: TimeInterval = 3600

  private func message(
    _ id: String, topic: String = "alerts", title: String? = nil, priority: Int = 3,
    hoursAgo: Double
  ) -> NtfyMessage {
    NtfyMessage(
      id: id, topic: topic, time: now.addingTimeInterval(-hoursAgo * hour), title: title,
      body: "body", priority: Priority(clamping: priority))
  }

  private func load(
    _ store: InMemoryHistoryStore, config: Config = Config()
  ) async throws -> Glance {
    try await Glance.load(
      store, config: config, since: now.addingTimeInterval(-24 * hour), now: now)
  }

  private func fill(_ store: InMemoryHistoryStore, _ count: Int) async throws {
    for index in 0..<count {
      try await store.append(
        message("n\(index)", topic: "noise", hoursAgo: Double(count - index) / 1000))
    }
  }

  @Test func anOldAskIsFoundBehindManyNewerRows() async throws {
    let store = InMemoryHistoryStore(clock: FakeClock(start: now))
    try await store.append(message("ask", title: "Approve", priority: 4, hoursAgo: 30))
    try await fill(store, 1500)
    let result = try await load(store)
    #expect(result.older.map(\.title) == ["Approve"])
    #expect(result.rest.map(\.count) == [1500])
  }

  @Test func theOldestWaitingMessageSetsHowFarBackItReads() async throws {
    let store = InMemoryHistoryStore(clock: FakeClock(start: now))
    try await store.append(message("m", topic: "muted", priority: 5, hoursAgo: 900))
    try await store.append(message("ask", title: "Approve", priority: 4, hoursAgo: 600))
    let config = Config(topicSettings: ["muted": TopicSettings(mute: true)])
    #expect(try await load(store, config: config).older.map(\.title) == ["Approve"])
    #expect(await store.entriesQueries.first?.since == now.addingTimeInterval(-600 * hour))
  }

  @Test func aMessageArrivingBetweenTwoPagesCountsNothingTwice() async throws {
    let store = InMemoryHistoryStore(clock: FakeClock(start: now))
    try await fill(store, 1200)
    let late = message("late", topic: "other", hoursAgo: 0)
    await store.setAfterEntries { _ in _ = try? await store.append(late) }
    let result = try await load(store)
    #expect(result.rest.first { $0.topic == "noise" }?.count == 1200)
  }

  @Test func anUnreadableHistoryIsAnError() async throws {
    let store = InMemoryHistoryStore(clock: FakeClock(start: now))
    await store.setReadFailure(.storage("broken"))
    await #expect(throws: NtfyError.self) { try await load(store) }
  }
}
