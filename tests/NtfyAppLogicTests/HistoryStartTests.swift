import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// What the History window shows when it opens.
@MainActor @Suite struct HistoryStartTests {
  @Test func opensOnOpenWithoutTheSearchFiltersAndSelectionOfBefore() async {
    let rig = HistoryModelRig()
    await rig.add("calm", topic: "ci", age: 20)
    await rig.add("four", age: 10, priority: .high)
    await rig.start()
    rig.model.show(.topic("ci"))
    rig.model.searchText = "calm"
    rig.model.minPriority = .default
    rig.model.dateFilter = .week
    rig.model.unreadOnly = true
    await rig.model.select(MessageKey(topic: "ci", id: "calm"))

    rig.model.opened()
    await rig.model.refresh()

    #expect(rig.model.scope == .open)
    #expect(rig.model.searchText.isEmpty)
    #expect(!rig.model.isNarrowing)
    #expect(rig.model.selection == nil)
    #expect(rig.model.detail == nil)
    #expect(rig.ids() == ["four"])
    rig.model.stop()
  }

  @Test func showsTheMessageAskedForAfterOpening() async {
    let rig = HistoryModelRig()
    await rig.add("calm", topic: "ci", age: 20)
    await rig.add("four", age: 10, priority: .high)
    await rig.start()

    rig.model.opened()
    await rig.model.apply(selection: MessageKey(topic: "ci", id: "calm"))

    #expect(rig.model.scope == .topic("ci"))
    #expect(rig.ids() == ["calm"])
    #expect(rig.model.shownKey == MessageKey(topic: "ci", id: "calm"))
    rig.model.stop()
  }

  @Test func leavesWhatIsUnreadUnread() async throws {
    let rig = HistoryModelRig()
    await rig.add("four", age: 10, priority: .high)
    await rig.start()

    rig.model.opened()
    await rig.model.refresh()

    let four = try await rig.pipeline.history.message(topic: "alerts", id: "four")
    #expect(four?.isRead == false)
    #expect(four?.isAcknowledged == false)
    rig.model.stop()
  }
}
