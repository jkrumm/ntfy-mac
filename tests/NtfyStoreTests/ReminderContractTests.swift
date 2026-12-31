import Foundation
import NtfyCore
import Testing

@Suite struct ReminderContractTests {
  @Test(arguments: Backend.allCases)
  func theNextReminderIsTheEarliestAfterTheGivenTime(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    try await rig.store.append(rig.message("1", at: 0))
    try await rig.store.append(rig.message("2", at: 1))
    let start = rig.clock.now()
    let early = start.addingTimeInterval(300)
    let late = start.addingTimeInterval(900)
    #expect(try await rig.store.nextReminder(after: start) == nil)

    try await rig.store.snooze(topic: "alerts", id: "1", until: late)
    try await rig.store.snooze(topic: "alerts", id: "2", until: early)

    #expect(try await rig.store.nextReminder(after: start) == early)
    #expect(try await rig.store.nextReminder(after: early) == late)
    #expect(try await rig.store.nextReminder(after: late) == nil)
  }
}
