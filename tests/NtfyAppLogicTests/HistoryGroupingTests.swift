import Foundation
import NtfyAppLogic
import NtfyCore
import Testing

/// The rows of the log over the in-memory store: repeats and outages as one. The clock stands at
/// 22:13 UTC, so an age under 22 hours is today.
@MainActor
@Suite struct HistoryGroupingTests {
  private let day: TimeInterval = 24 * 60 * 60

  private func key(_ id: String) -> MessageKey { MessageKey(topic: "alerts", id: id) }

  private func repeats(
    _ rig: HistoryModelRig, _ ids: [String], age: TimeInterval = 0,
    priority: Priority = .default
  ) async {
    for (index, id) in ids.enumerated() {
      await rig.add(
        id, age: age + Double(ids.count - index), title: "Build", body: "passed #\(index)",
        priority: priority)
    }
  }

  private func monitor(_ rig: HistoryModelRig, _ id: String, _ state: String, age: TimeInterval)
    async
  {
    await rig.add(
      id, age: age, title: "db \(state) [Uptime-Kuma]", body: state,
      priority: state == "Down" ? .high : .default)
  }

  private func stored(_ rig: HistoryModelRig) async throws -> [String] {
    try await rig.pipeline.history.entries(HistoryQuery(limit: 1000)).map(\.message.id).sorted()
  }

  @Test func repeatsOfOneDayAreOneRowAndOfTwoDaysTwo() async throws {
    let rig = HistoryModelRig()
    await repeats(rig, ["a", "b", "c", "d", "e"])
    await rig.start()
    #expect(rig.model.groups.map(\.count) == [5])
    #expect(rig.model.groups.first?.key == key("e"))

    await repeats(rig, ["old"], age: day)
    await rig.model.refresh()
    #expect(rig.model.groups.map(\.count) == [5, 1])
    #expect(rig.model.days.count == 2)
  }

  @Test func anotherFirstLineIsItsOwnRow() async {
    let rig = HistoryModelRig()
    await repeats(rig, ["a", "b"])
    await rig.add("c", title: "Build", body: "failed")
    await rig.start()
    #expect(rig.model.groups.map(\.count) == [1, 2])
  }

  @Test func aDownAndItsUpAreOneRecoveredRow() async {
    let rig = HistoryModelRig()
    // Across midnight: the pair stands on the day of the Up.
    await monitor(rig, "down", "Down", age: 22 * 3600 + 14 * 60)
    await monitor(rig, "up", "Up", age: 22 * 3600 + 3 * 60)
    await rig.start()
    let row = rig.model.groups.first
    #expect(rig.model.groups.count == 1)
    #expect(row?.title == "db")
    #expect(row?.outageText(now: rig.pipeline.clock.now()) == "recovered, 11 min")
  }

  @Test func anUpWhoseDownIsHiddenClaimsNoLength() async {
    let rig = HistoryModelRig()
    await monitor(rig, "up", "Up", age: 60)
    await rig.start()
    let now = rig.pipeline.clock.now()
    #expect(rig.model.groups.map { $0.outageText(now: now) } == [nil])
  }

  @Test func anOutageThatLastsSaysSinceWhen() async {
    let rig = HistoryModelRig()
    await monitor(rig, "first", "Down", age: 24 * 60)
    await monitor(rig, "again", "Down", age: 60)
    await rig.start()
    let now = rig.pipeline.clock.now()
    #expect(rig.model.groups.map { $0.outageText(now: now) } == ["down for 24 min"])
  }

  @Test func doneReachesAMemberBeyondTheLoadedPage() async throws {
    let rig = HistoryModelRig(pageSize: 2)
    await repeats(rig, ["a", "b", "c", "d"], priority: .high)
    await rig.start()
    #expect(rig.model.rows.count == 2)
    await rig.model.done(key("d"))
    let waiting = await rig.pipeline.history.unacknowledged(minPriority: .high)
    #expect(waiting.isEmpty)
  }

  @Test func deleteReachesAMemberBeyondTheLoadedPage() async throws {
    let rig = HistoryModelRig(pageSize: 2)
    await repeats(rig, ["a", "b", "c", "d"])
    await rig.start()
    let deletion = try #require(await rig.model.deletion(of: key("d")))
    #expect(deletion.question == "Delete these 4 messages?")
    await rig.model.delete(deletion)
    #expect(try await stored(rig).isEmpty)
  }

  @Test func deleteKeepsWhatTheSearchHidesAndWhatArrivesWhileItAsks() async throws {
    let rig = HistoryModelRig()
    await rig.add("hit1", age: 3, title: "Build", body: "passed #1 main")
    await rig.add("hidden", age: 2, title: "Build", body: "passed #2 topic")
    await rig.add("hit2", age: 1, title: "Build", body: "passed #3 main")
    await rig.start()
    rig.model.searchText = "main"
    await rig.model.refresh()
    #expect(rig.model.groups.map(\.count) == [2])
    let deletion = try #require(await rig.model.deletion(of: key("hit2")))
    await rig.add("late", title: "Build", body: "passed #4 main")
    await rig.model.delete(deletion)
    #expect(try await stored(rig) == ["hidden", "late"])
  }

  @Test func selectingAnOlderMemberHighlightsItsGroup() async {
    let rig = HistoryModelRig()
    await repeats(rig, ["a", "b", "c"])
    await rig.start()
    await rig.model.select(key("a"))
    #expect(rig.model.highlightedKey == key("c"))
    #expect(rig.model.shownGroup?.count == 3)
    // Only the shown message is read.
    #expect(rig.model.rows.filter(\.isRead).map(\.key) == [key("a")])
  }
}
