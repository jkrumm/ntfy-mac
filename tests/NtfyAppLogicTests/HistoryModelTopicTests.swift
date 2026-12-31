import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

@MainActor @Suite struct HistoryModelTopicTests {
  @Test func aNewMessageMovesItsTopicToTheTop() async {
    let rig = HistoryModelRig()
    await rig.add("a1", topic: "alerts", age: 30)
    await rig.add("b1", topic: "builds", age: 10)
    await rig.start()
    #expect(rig.model.topics.first?.topic == "builds")
    await rig.add("a2", topic: "alerts", age: 1)
    await rig.model.refresh()
    #expect(rig.model.topics.map(\.topic) == ["alerts", "builds"])
    rig.model.stop()
  }

  @Test func theUrgentMarkerNeedsAnUnacknowledgedUrgentMessage() async {
    let rig = HistoryModelRig()
    await rig.add("hot", topic: "alerts", age: 5, priority: .max)
    await rig.add("calm", topic: "builds", age: 4, priority: .default)
    await rig.add("done", topic: "cron", age: 3, priority: .max)
    try? await rig.pipeline.history.acknowledge(topic: "cron", id: "done")
    await rig.start()
    #expect(rig.model.urgentTopics == ["alerts"])
    rig.model.stop()
  }

  @Test func theLogIsNewestFirstAndGroupedByDay() async {
    let rig = HistoryModelRig()
    await rig.add("old", age: 3 * 86_400)
    await rig.add("mid", age: 100)
    await rig.add("new", age: 10)
    await rig.start()
    #expect(rig.model.rows.map(\.key.id) == ["new", "mid", "old"])
    #expect(rig.model.days.count == 2)
    #expect(rig.model.days.first?.rows.map(\.key.id) == ["new", "mid"])
    rig.model.stop()
  }

  @Test func aDigestListsItsMessagesAloneUntilShowAll() async {
    let rig = HistoryModelRig()
    await rig.add("a1", topic: "alerts", age: 30)
    await rig.add("b1", topic: "builds", age: 20)
    await rig.add("b2", topic: "builds", age: 10, title: "other", body: "other")
    await rig.start()
    rig.model.selectedTopic = "alerts"
    await rig.model.apply(digest: [MessageRef(topic: "builds", id: "b1")])
    #expect(rig.model.scope == .all)
    #expect(rig.ids() == ["b1"])
    #expect(rig.model.resultCount == 1)
    rig.model.show(.all)
    await rig.model.refresh()
    #expect(rig.model.digest == nil)
    #expect(rig.ids() == ["b2", "b1", "a1"])
    await rig.model.apply(digest: [])
    #expect(rig.ids().isEmpty)
    rig.model.selectedTopic = "builds"
    await rig.model.refresh()
    #expect(rig.ids() == ["b2", "b1"])
    rig.model.stop()
  }

  @Test func narrowingExcludesTheTopicAndClearingKeepsIt() async {
    let rig = HistoryModelRig()
    await rig.add("a1", topic: "alerts")
    await rig.start()
    rig.model.selectedTopic = "alerts"
    #expect(!rig.model.isNarrowing)
    rig.model.unreadOnly = true
    rig.model.minPriority = .high
    #expect(rig.model.isNarrowing)
    rig.model.clearNarrowing()
    #expect(!rig.model.isNarrowing)
    #expect(rig.model.selectedTopic == "alerts")
    rig.model.stop()
  }
}
