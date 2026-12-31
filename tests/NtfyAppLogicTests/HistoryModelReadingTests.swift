import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// What the window asks the store for, counted on the in-memory fake.
@MainActor @Suite struct HistoryModelReadingTests {
  private func rig(_ count: Int, pageSize: Int = 50) async -> HistoryModelRig {
    let rig = HistoryModelRig(pageSize: pageSize)
    for index in 0..<count { await rig.add("m\(index)", age: Double(count - index)) }
    await rig.start()
    return rig
  }

  private func key(_ id: String) -> MessageKey { MessageKey(topic: "alerts", id: id) }

  @Test func theTwentiethPageAsksForOnePage() async {
    let rig = await rig(1000)
    for _ in 0..<18 { await rig.model.loadMore() }
    let before = await rig.pipeline.history.entriesQueries.count
    await rig.model.loadMore()
    let asked = await rig.pipeline.history.entriesQueries.dropFirst(before)
    #expect(asked.map(\.limit) == [50])
    #expect(rig.model.rows.count == 1000)
    rig.model.stop()
  }

  @Test func openingTheHistoryReadsNoUnacknowledgedMessage() async {
    let rig = HistoryModelRig()
    await rig.add("a", priority: .max)
    await rig.start()
    #expect(rig.model.clearableByTopic == ["alerts": 1])
    #expect(rig.model.urgentTopics == ["alerts"])
    #expect(await rig.pipeline.history.unacknowledgedReadCount == 0)
    rig.model.stop()
  }

  @Test func oneSelectionReadsOneMessageAndNoList() async {
    let rig = await rig(3)
    // A list asks for one page; the open count's read does not.
    let listReads = {
      await rig.pipeline.history.entriesQueries.count { $0.limit == HistoryModel.defaultPageSize }
    }
    let lists = await listReads()
    let messages = await rig.pipeline.history.messageReadCount
    await rig.model.select(key("m1"))
    // The change signal of marking it read is followed too.
    await rig.model.refresh()
    #expect(rig.model.detail?.isRead == true)
    #expect(await rig.pipeline.history.messageReadCount == messages + 1)
    #expect(await listReads() == lists)
    rig.model.stop()
  }

  @Test func theMessageBeforeStaysUntilTheNextOneIsRead() async {
    let rig = await rig(2)
    await rig.model.select(key("m0"))
    let gate = ReadGate()
    await rig.pipeline.history.setBeforeMessage { id in
      if id == "m1" { await gate.wait() }
    }
    let selecting = Task { await rig.model.select(key("m1")) }
    #expect(await NtfyTesting.eventually { await gate.held })
    #expect(rig.model.detail?.key == key("m0"))
    #expect(!rig.model.isDetailCurrent)
    #expect(rig.model.shownKey == nil)
    // Without a key an action has nothing to act on.
    await rig.model.acknowledge()
    #expect(!rig.model.showsDetailSpinner)
    #expect(await rig.eventually { rig.pipeline.clock.sleeperCount == 1 })
    rig.pipeline.clock.advance(by: .milliseconds(200))
    #expect(await rig.eventually { rig.model.showsDetailSpinner })
    await gate.open()
    await selecting.value
    #expect(rig.model.detail?.key == key("m1"))
    #expect(!rig.model.showsDetailSpinner)
    #expect(rig.model.rows.allSatisfy { !$0.isAcknowledged })
    rig.model.stop()
  }

  @Test func aFailedReadSaysSoAndSelectingAgainRetries() async {
    let rig = await rig(2)
    await rig.model.select(key("m0"))
    await rig.pipeline.history.setReadFailure(.storage("locked"))
    await rig.model.select(key("m1"))
    #expect(rig.model.detailFailure != nil)
    #expect(!rig.model.isDetailCurrent)
    #expect(rig.model.rows.first { $0.key == key("m1") }?.isRead == false)
    await rig.pipeline.history.setReadFailure(nil)
    await rig.model.select(key("m1"))
    #expect(rig.model.detailFailure == nil)
    #expect(rig.model.detail?.key == key("m1"))
    #expect(rig.model.detail?.isRead == true)
    rig.model.stop()
  }

  @Test func aMessageArrivingBetweenTwoPagesGivesNoDoubleAndNoGap() async {
    let rig = await rig(5, pageSize: 2)
    await rig.add("new", age: -1)
    await rig.model.loadMore()
    await rig.model.refresh()
    #expect(rig.ids() == ["new", "m4", "m3", "m2", "m1"])
    await rig.model.loadMore()
    #expect(rig.ids() == ["new", "m4", "m3", "m2", "m1", "m0"])
    #expect(!rig.model.hasMore)
    rig.model.stop()
  }

  @Test func aDeletedMessageLeavesALoadedPage() async throws {
    let rig = await rig(4, pageSize: 2)
    await rig.model.loadMore()
    try await rig.pipeline.history.withdraw(topic: "alerts", sequenceID: "m1")
    await rig.model.refresh()
    #expect(rig.ids() == ["m3", "m2", "m0"])
    rig.model.stop()
  }

  @Test func anOlderCatchUpMessageTakesItsPlace() async {
    let rig = await rig(4, pageSize: 2)
    await rig.model.loadMore()
    await rig.add("late", age: 2.5)
    await rig.model.refresh()
    #expect(rig.ids() == ["m3", "m2", "late", "m1", "m0"])
    rig.model.stop()
  }

  @Test func aMessageArrivingWithHisOwnReadIsShown() async {
    let rig = await rig(2)
    await rig.add("new", age: -1)
    await rig.model.select(key("m0"))
    #expect(rig.ids() == ["new", "m1", "m0"])
    #expect(rig.model.rows.last?.isRead == true)
    rig.model.stop()
  }
}
