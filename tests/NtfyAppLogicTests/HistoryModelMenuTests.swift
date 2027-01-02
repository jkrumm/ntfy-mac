import Foundation
import NtfyCore
import NtfyTesting
import Testing

@testable import NtfyAppLogic

/// What the Message menu relies on: where the selection goes after a delete, and which entries are on.
@MainActor @Suite struct HistoryModelMenuTests {
  private let alerts = MessageKey(topic: "alerts", id: "a")

  /// Three rows, newest first: "n", the group of "m1" and "m2", "o".
  private func threeRows() async -> HistoryModelRig {
    let rig = HistoryModelRig()
    await rig.add("o", age: 4, title: "Old")
    await rig.add("m1", age: 3, title: "Build", body: "passed #1")
    await rig.add("m2", age: 2, title: "Build", body: "passed #2")
    await rig.add("n", age: 1, title: "New")
    await rig.start()
    return rig
  }

  @Test func deletingTheChosenGroupSelectsTheNextRow() async throws {
    let rig = await threeRows()
    await rig.model.select(alerts.withID("m1"))
    let deletion = try #require(await rig.model.deletion(of: alerts.withID("m1")))
    #expect(deletion.keys.count == 2)
    await rig.model.delete(deletion)
    #expect(rig.model.selection == alerts.withID("o"))
    #expect(rig.ids() == ["n", "o"])
    rig.model.stop()
  }

  @Test func deletingTheLastRowSelectsTheOneBefore() async throws {
    let rig = await threeRows()
    await rig.model.select(alerts.withID("o"))
    let deletion = try #require(await rig.model.deletion(of: alerts.withID("o")))
    await rig.model.delete(deletion)
    #expect(rig.model.selection == alerts.withID("m2"))
    rig.model.stop()
  }

  @Test func deletingAnotherRowKeepsTheSelection() async throws {
    let rig = await threeRows()
    await rig.model.select(alerts.withID("n"))
    let deletion = try #require(await rig.model.deletion(of: alerts.withID("o")))
    await rig.model.delete(deletion)
    #expect(rig.model.selection == alerts.withID("n"))
    rig.model.stop()
  }

  @Test func aFailedDeleteKeepsTheSelection() async throws {
    let rig = await threeRows()
    await rig.model.select(alerts.withID("m1"))
    let deletion = try #require(await rig.model.deletion(of: alerts.withID("m1")))
    await rig.pipeline.history.setWithdrawFailure(.storage("full"))
    await rig.model.delete(deletion)
    #expect(rig.model.selection == alerts.withID("m1"))
    #expect(rig.ids().count == 4)
    rig.model.stop()
  }

  @Test func theMenuEntriesFollowTheMessageOnScreen() async {
    let rig = HistoryModelRig()
    await rig.add("a", priority: .high)
    await rig.start()
    // Without a selection only Done All and Read All have something to act on.
    #expect(MessageCommand.allCases.filter(rig.model.canRun) == [.clear, .readAll])
    await rig.model.select(alerts)
    #expect(
      MessageCommand.allCases.filter(rig.model.canRun)
        == [.done, .clear, .toggleRead, .remind, .copyText, .delete])
    await rig.model.done(alerts)
    #expect(
      MessageCommand.allCases.filter(rig.model.canRun)
        == [.toggleRead, .remind, .copyText, .delete])
    rig.model.stop()
  }
}
