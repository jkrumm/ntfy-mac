import Foundation
import NtfyCore
import NtfyTesting
import Synchronization
import Testing

private let now = Date(timeIntervalSince1970: 1_700_000_000)

@Suite struct DigestBuilderTests {
  private func store(_ clock: FakeClock = FakeClock(start: now)) -> InMemoryHistoryStore {
    InMemoryHistoryStore(clock: clock)
  }

  @discardableResult
  private func add(
    _ history: InMemoryHistoryStore, topic: String = "ci", id: String, ageMinutes: Double = 5,
    priority: Int = 3, notified: Bool = true
  ) async -> NtfyMessage {
    let message = NtfyMessage(
      id: id, topic: topic, time: now.addingTimeInterval(-ageMinutes * 60), title: "T\(id)",
      body: "body \(id)", priority: Priority(clamping: priority))
    _ = try? await history.append(message)
    if notified { await history.markNotified(topic: topic, id: id, at: now) }
    return message
  }

  private func count(
    _ history: InMemoryHistoryStore, config: Config = Config(), includingQueued: Bool = false
  ) async throws -> Int {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = .gmt
    return try await DigestBuilder(inbox: history).digest(
      since: now.addingTimeInterval(-3600), config: config, now: now, calendar: utc,
      includingQueued: includingQueued
    ).count
  }

  @Test func onlyMessagesThatWereShownAndNotMutedAreCounted() async throws {
    let history = store()
    await add(history, id: "shown")
    await add(history, id: "never-shown", notified: false)
    await add(history, topic: "muted", id: "muted")
    await add(history, topic: "quiet", id: "low", priority: 2)
    await add(history, id: "old", ageMinutes: 600)
    var config = Config()
    config.updateTopic("muted") { $0.mute = true }
    config.updateTopic("quiet") { $0.minPriority = 3 }
    #expect(try await count(history, config: config) == 1)
  }

  @Test func queuedMessagesCountOnlyWhenAskedForAndNotAcknowledged() async throws {
    let history = store()
    await add(history, id: "shown", ageMinutes: 6)
    await add(history, id: "queued", notified: false)
    await add(history, id: "acked", notified: false)
    try await history.acknowledge(topic: "ci", id: "acked")
    await add(history, topic: "muted", id: "muted", notified: false)
    var config = Config()
    config.updateTopic("muted") { $0.mute = true }
    #expect(try await count(history, config: config) == 1)
    #expect(try await count(history, config: config, includingQueued: true) == 2)
  }

  @Test func aTopicHiddenFromAllStillCounts() async throws {
    let history = store()
    await add(history, topic: "noise", id: "n1")
    var config = Config()
    config.updateTopic("noise") { $0.hideFromAll = true }
    #expect(try await count(history, config: config) == 1)
  }

  @Test func aMessageAfterTheDigestsMomentIsLeftForTheNextOne() async throws {
    let history = store()
    await add(history, id: "before")
    await add(history, id: "after", ageMinutes: -1)
    #expect(try await count(history) == 1)
  }

  @Test func moreThanOnePageOfHistoryIsCounted() async throws {
    let history = store()
    for index in 0..<1001 { await add(history, id: "m\(index)") }
    #expect(try await count(history) == 1001)
  }
}

/// The summarizer of an endpoint is built only with a key.
@Suite struct SummarizerProviderTests {
  private final class Made: Sendable {
    let calls = Mutex<[[String]]>([])
  }

  private func provider(key: String?, made: Made) -> SummarizerProvider {
    SummarizerProvider(
      keys: InMemorySecretStore(token: key),
      make: { endpoint, key, model, insecure in
        made.calls.withLock { $0.append([endpoint, key, model, String(insecure)]) }
        return ScriptedSummarizer()
      },
      device: { nil })
  }

  @Test func withoutAKeyNothingIsBuilt() async {
    let made = Made()
    for key in [nil, ""] {
      let built = await provider(key: key, made: made).summarizer(
        endpoint: "https://x.example.com", model: "haiku", allowInsecure: false)
      #expect(built == nil)
    }
    #expect(made.calls.withLock { $0 }.isEmpty)
  }

  @Test func aSummarizerGetsItsEndpointKeyAndModel() async {
    let made = Made()
    let built = await provider(key: "door", made: made).summarizer(
      endpoint: "https://gw.example.com/anthropic", model: "haiku", allowInsecure: true)
    #expect(built != nil)
    #expect(
      made.calls.withLock { $0 } == [["https://gw.example.com/anthropic", "door", "haiku", "true"]])
  }
}
