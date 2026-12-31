import Foundation
import NtfyCore
import Testing

/// What the History window needs from a store, run against both implementations.
@Suite struct HistoryBrowsingContractTests {
  @Test(arguments: Backend.allCases)
  func aPageAfterAMessageIsAnchoredOnItsTimeAndStoreOrder(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1", at: 0))
    try await rig.store.append(rig.message("2", at: 10))
    try await rig.store.append(rig.message("3", at: 10))
    try await rig.store.append(rig.message("4", at: 20))

    func ids(_ anchor: String, limit: Int = 10) async throws -> [String] {
      let stored = try #require(try await rig.store.message(topic: "alerts", id: anchor))
      return try await rig.store.entries(
        HistoryQuery(limit: limit, offset: 3), after: stored.position
      ).map(\.message.id)
    }
    #expect(try await ids("4", limit: 2) == ["3", "2"])
    #expect(try await ids("3") == ["2", "1"])
    #expect(try await ids("1") == [])
    // A newer message shifts nothing.
    try await rig.store.append(rig.message("5", at: 30))
    #expect(try await ids("3") == ["2", "1"])
  }

  @Test(arguments: Backend.allCases)
  func marksFollowTheFiltersDownToTheAnchor(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1", at: 0, body: "disk"))
    try await rig.store.append(rig.message("2", at: 10, body: "disk"))
    try await rig.store.append(rig.message("3", at: 10, body: "other"))
    try await rig.store.append(rig.message("4", at: 20, body: "disk"))
    try await rig.store.markRead(topic: "alerts", id: "2")
    let anchor = try #require(try await rig.store.message(topic: "alerts", id: "2"))

    let marks = try await rig.store.marks(HistoryQuery(limit: 1), through: anchor.position)
    #expect(marks.map(\.position.id) == ["4", "3", "2"])
    #expect(marks.map { $0.readAt != nil } == [false, false, true])
    let all = try await rig.store.marks(HistoryQuery(text: "disk"), through: nil)
    #expect(all.map(\.position.id) == ["4", "2", "1"])
    #expect(all[1].position == anchor.position)
  }

  @Test(arguments: Backend.allCases)
  func unacknowledgedCountsAreByTopic(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1", topic: "a", priority: .high))
    try await rig.store.append(rig.message("2", topic: "a", priority: .max))
    try await rig.store.append(rig.message("3", topic: "b", priority: .high))
    try await rig.store.append(rig.message("4", topic: "c", priority: .default))
    try await rig.store.acknowledge(topic: "b", id: "3")
    #expect(try await rig.store.unacknowledgedCounts(minPriority: .high) == ["a": 2])
  }

  @Test(arguments: Backend.allCases)
  func countHonoursEveryFilterAndIgnoresPaging(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    try await rig.store.append(
      rig.message("1", topic: "a", at: 0, body: "deploy ok", priority: .low))
    try await rig.store.append(
      rig.message("2", topic: "a", at: 10, body: "deploy failed", priority: .high))
    try await rig.store.append(rig.message("3", topic: "b", at: 20, body: "disk", priority: .max))
    try await rig.store.append(rig.message("4", topic: "b", at: 21, sequenceID: "3"))
    try await rig.store.markRead(topic: "a", id: "2")

    func count(_ query: HistoryQuery) async throws -> Int { try await rig.store.count(query) }
    #expect(try await count(HistoryQuery()) == 3)
    #expect(try await count(HistoryQuery(limit: 1, offset: 1)) == 3)
    #expect(try await count(HistoryQuery(topic: "a")) == 2)
    #expect(try await count(HistoryQuery(unreadOnly: true)) == 2)
    #expect(try await count(HistoryQuery(minPriority: .high)) == 1)
    #expect(try await count(HistoryQuery(since: rig.clock.now().addingTimeInterval(5))) == 2)
    #expect(try await count(HistoryQuery(until: rig.clock.now().addingTimeInterval(10))) == 2)
    #expect(try await count(HistoryQuery(until: rig.clock.now().addingTimeInterval(-1))) == 0)
    #expect(try await count(HistoryQuery(text: "deploy")) == 2)
    #expect(try await count(HistoryQuery(topic: "a", text: "failed")) == 1)
    #expect(try await count(HistoryQuery(text: "\"")) == 0)
    #expect(try await count(HistoryQuery(topic: "missing")) == 0)
  }

  @Test(arguments: Backend.allCases)
  func excludingTopicsLeavesThemOutOfEntriesAndCountAndKeepsPaging(_ backend: Backend)
    async throws
  {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1", topic: "a", at: 0, body: "deploy"))
    try await rig.store.append(rig.message("2", topic: "b", at: 10, body: "deploy"))
    try await rig.store.append(rig.message("3", topic: "c", at: 20, body: "deploy"))
    try await rig.store.append(rig.message("4", topic: "a", at: 30, body: "other"))

    func ids(_ query: HistoryQuery) async throws -> [String] {
      try await rig.store.entries(query).map(\.message.id)
    }
    #expect(try await ids(HistoryQuery(excludingTopics: ["b", "c"])) == ["4", "1"])
    #expect(try await rig.store.count(HistoryQuery(excludingTopics: ["b", "c"])) == 2)
    #expect(try await rig.store.count(HistoryQuery(limit: 1, excludingTopics: ["b"])) == 3)
    #expect(try await ids(HistoryQuery(limit: 1, offset: 1, excludingTopics: ["b"])) == ["3"])
    #expect(try await ids(HistoryQuery(text: "deploy", excludingTopics: ["a"])) == ["3", "2"])
    #expect(try await ids(HistoryQuery(unreadOnly: true, excludingTopics: ["a"])) == ["3", "2"])
    #expect(try await ids(HistoryQuery(topic: "b", excludingTopics: ["a"])) == ["2"])
    #expect(try await ids(HistoryQuery(excludingTopics: [])) == ["4", "3", "2", "1"])
  }

  @Test(arguments: Backend.allCases)
  func onlyReturnsExactlyTheListedMessages(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1", topic: "a", at: 0))
    try await rig.store.append(rig.message("2", topic: "b", at: 10))
    try await rig.store.append(rig.message("1", topic: "b", at: 20))
    try await rig.store.append(rig.message("3", topic: "muted", at: 30))

    let listed = [
      MessageRef(topic: "a", id: "1"), MessageRef(topic: "muted", id: "3"),
      MessageRef(topic: "a", id: "gone"),
    ]
    let query = HistoryQuery(only: listed)
    #expect(try await rig.store.entries(query).map(\.message.topic) == ["muted", "a"])
    #expect(try await rig.store.count(query) == 2)
    #expect(try await rig.store.entries(HistoryQuery(only: [])).isEmpty)
    #expect(try await rig.store.count(HistoryQuery(only: [])) == 0)
    let many = listed + (0..<1_000).map { MessageRef(topic: "a", id: "none-\($0)") }
    #expect(try await rig.store.count(HistoryQuery(only: many)) == 2)
  }

  @Test(arguments: Backend.allCases)
  func unacknowledgedFromListsWhatStillWaitsAndComposesWithTheOtherFilters(_ backend: Backend)
    async throws
  {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1", topic: "a", at: 0, body: "disk", priority: .max))
    try await rig.store.append(rig.message("2", topic: "b", at: 10, body: "disk", priority: .high))
    try await rig.store.append(rig.message("3", topic: "a", at: 20, priority: .max))
    try await rig.store.append(rig.message("4", topic: "a", at: 30, priority: .default))
    try await rig.store.acknowledge(topic: "a", id: "3")

    func ids(_ query: HistoryQuery) async throws -> [String] {
      try await rig.store.entries(query).map(\.message.id)
    }
    #expect(try await ids(HistoryQuery(unacknowledgedFrom: .high)) == ["2", "1"])
    #expect(try await ids(HistoryQuery(unacknowledgedFrom: .max)) == ["1"])
    #expect(try await ids(HistoryQuery(unacknowledgedFrom: .default)) == ["4", "2", "1"])
    #expect(try await ids(HistoryQuery(minPriority: .max, unacknowledgedFrom: .high)) == ["1"])
    #expect(try await ids(HistoryQuery(text: "disk", unacknowledgedFrom: .high)) == ["2", "1"])
    #expect(try await rig.store.count(HistoryQuery(limit: 1, unacknowledgedFrom: .high)) == 2)
    // The same rule as `unacknowledged(minPriority:)`.
    let waiting = try await rig.store.unacknowledged(minPriority: .high).map(\.message.id)
    #expect(Set(waiting) == Set(try await ids(HistoryQuery(unacknowledgedFrom: .high))))
  }

  @Test(arguments: Backend.allCases)
  func topicsSummariseVisibleMessagesNewestFirst(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    #expect(try await rig.store.topics().isEmpty)
    try await rig.store.append(rig.message("1", topic: "old", at: 0))
    try await rig.store.append(rig.message("2", topic: "busy", at: 10))
    try await rig.store.append(rig.message("3", topic: "busy", at: 30))
    try await rig.store.append(rig.message("4", topic: "busy", at: 40, sequenceID: "3"))
    try await rig.store.append(rig.message("5", topic: "gone", at: 50))
    try await rig.store.append(rig.message("6", topic: "tie", at: 20))
    try await rig.store.append(rig.message("7", topic: "alpha", at: 20))
    try await rig.store.markRead(topic: "busy", id: "2")
    try await rig.store.withdraw(topic: "gone", sequenceID: "5")

    let start = rig.clock.now()
    let topics = try await rig.store.topics()
    #expect(topics.map(\.topic) == ["busy", "alpha", "tie", "old"])
    let busy = try #require(topics.first)
    #expect(busy.total == 2)
    #expect(busy.unread == 1)
    #expect(busy.newest == start.addingTimeInterval(40))
    #expect(topics.last?.unread == 1)
  }

  @Test(arguments: Backend.allCases)
  func markUnreadReversesReadButKeepsAcknowledgement(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1"))
    try await rig.store.acknowledge(topic: "alerts", id: "1")
    try await rig.store.markUnread(topic: "alerts", id: "1")
    let stored = try #require(try await rig.store.message(topic: "alerts", id: "1"))
    #expect(!stored.isRead)
    #expect(stored.isAcknowledged)
    #expect(try await rig.store.topics().first?.unread == 1)
    try await rig.store.markRead(topic: "alerts", id: "1")
    #expect(try await rig.store.message(topic: "alerts", id: "1")?.isRead == true)
  }

  @Test(arguments: Backend.allCases)
  func theContentTypeRoundTrips(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1", at: 0, contentType: "text/markdown"))
    try await rig.store.append(rig.message("2", at: 1))
    let found = try #require(try await rig.store.message(topic: "alerts", id: "1"))
    #expect(found.message.contentType == "text/markdown")
    #expect(found.message.isMarkdown)
    #expect(try await rig.store.message(topic: "alerts", id: "2")?.message.isMarkdown == false)
  }
}
