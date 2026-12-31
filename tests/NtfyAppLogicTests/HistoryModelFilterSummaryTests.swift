import NtfyCore
import Testing

@testable import NtfyAppLogic

/// The line above the list that says what the filters hide behind.
@MainActor @Suite struct HistoryModelFilterSummaryTests {
  /// Two unread urgent messages, one of them old, one calm unread and one urgent read.
  private func started() async -> HistoryModelRig {
    let rig = HistoryModelRig()
    await rig.add("hot", age: 1, priority: .high)
    await rig.add("calm", age: 2)
    await rig.add("seen", age: 3, priority: .high)
    await rig.add("old", age: 20 * 86_400, priority: .max)
    await rig.pipeline.history.markRead(topic: "alerts", id: "seen")
    await rig.start()
    return rig
  }

  private func summary(_ rig: HistoryModelRig, _ change: (HistoryModel) -> Void) async -> String? {
    change(rig.model)
    await rig.model.refresh()
    return rig.model.filterSummary
  }

  @Test func thereIsNoLineWithoutAFilter() async {
    let rig = await started()
    #expect(rig.model.filterSummary == nil)
    let searched = await summary(rig) { $0.searchText = "body" }
    #expect(searched == nil)
    rig.model.stop()
  }

  @Test func theLineNamesUnread() async {
    let rig = await started()
    let line = await summary(rig) { $0.unreadOnly = true }
    #expect(line == "Unread: 3 messages")
    rig.model.stop()
  }

  @Test func theLineNamesThePriority() async {
    let rig = await started()
    let high = await summary(rig) { $0.minPriority = .high }
    #expect(high == "Priority 4 and up: 3 messages")
    let urgent = await summary(rig) { $0.minPriority = .max }
    #expect(urgent == "Urgent only: 1 message")
    rig.model.stop()
  }

  @Test func theLineNamesTheDate() async {
    let rig = await started()
    let week = await summary(rig) { $0.dateFilter = .week }
    #expect(week == "Last 7 days: 3 messages")
    rig.model.stop()
  }

  @Test func theLineNamesAllThreeAndShowAllDropsThem() async {
    let rig = await started()
    let line = await summary(rig) {
      $0.unreadOnly = true
      $0.minPriority = .high
      $0.dateFilter = .week
    }
    #expect(line == "Unread, priority 4 and up, last 7 days: 1 message")
    rig.model.clearNarrowing()
    await rig.model.refresh()
    #expect(rig.model.filterSummary == nil)
    #expect(!rig.model.unreadOnly)
    #expect(rig.model.minPriority == nil)
    #expect(rig.model.dateFilter == .all)
    #expect(rig.ids().count == 4)
    rig.model.stop()
  }
}
