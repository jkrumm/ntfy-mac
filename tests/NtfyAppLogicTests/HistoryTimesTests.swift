import Foundation
import NtfyAppLogic
import NtfyCore
import Testing

/// The times the message pane shows for a group of repeats, and that each one can be picked.
@MainActor
@Suite struct HistoryTimesTests {
  /// A model over `count` repeats of one message, "m0" the oldest.
  private func rig(_ count: Int) async -> HistoryModelRig {
    let rig = HistoryModelRig(pageSize: 100)
    for index in 0..<count {
      await rig.add("m\(index)", age: Double(count - index), title: "Build", body: "passed")
    }
    await rig.start()
    return rig
  }

  private func key(_ index: Int) -> MessageKey { MessageKey(topic: "alerts", id: "m\(index)") }

  @Test(arguments: [1, 3, HistoryTimes.listedLimit])
  func aSmallGroupShowsEveryTime(_ count: Int) async throws {
    let rig = await rig(count)
    let group = try #require(rig.model.groups.first)
    let times = HistoryTimes(of: group, shown: group.key)
    #expect(!times.isSummed)
    #expect(times.all.map(\.key) == (0..<count).map(key))
    #expect(times.shown.key == key(count - 1))
  }

  @Test func aLongGroupShowsTheFirstTheLastAndTheShownOne() async throws {
    let rig = await rig(40)
    await rig.model.select(key(20))
    let group = try #require(rig.model.shownGroup)
    let times = HistoryTimes(of: group, shown: key(20))
    #expect(times.isSummed)
    #expect([times.first.key, times.last.key, times.shown.key] == [key(0), key(39), key(20)])
  }

  @Test func everyMessageOfALongGroupCanBeSelected() async throws {
    let rig = await rig(40)
    await rig.model.select(key(39))
    let group = try #require(rig.model.shownGroup)
    let choices = HistoryTimes(of: group, shown: key(39)).all.map(\.key)
    #expect(choices == (0..<40).map(key))
    for choice in choices {
      await rig.model.select(choice)
      #expect(rig.model.detail?.key == choice)
      let shown = try #require(rig.model.shownGroup)
      #expect(HistoryTimes(of: shown, shown: choice).shown.key == choice)
    }
  }
}
