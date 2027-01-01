import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// A row of the menu bar panel as VoiceOver reads it.
@MainActor @Suite struct PanelRowTests {
  @Test func aRowHasItsQuestionsOptionsWhileSomeoneWaits() async throws {
    let rig = ModelRig()
    let now = rig.pipeline.clock.now()
    try await rig.pipeline.history.append(
      Question("Go?", options: ["Now", "Later"], timeout: 60).message(id: "q", at: now))
    rig.model.start()
    #expect(await rig.eventually { rig.model.glance != nil })
    let row = try #require(rig.model.panel?.rows.first)
    #expect(row.buttons(at: now).map(\.label) == ["Now", "Later"])
    #expect(row.buttons(at: now.addingTimeInterval(60)) == [])
    rig.model.stop()
  }

  @Test func aRowIsReadAsTopicTitleAgeAndWhetherItIsOpen() async throws {
    let rig = ModelRig()
    for (id, age) in [("h1", 9.0), ("h2", 8.0)] {
      try await rig.pipeline.history.append(
        rig.pipeline.message(id, topic: "disks", age: age, title: "Disk", priority: .high))
    }
    try await rig.pipeline.history.append(
      rig.pipeline.message("n", topic: "ci", age: 7, title: "Build"))
    rig.model.start()
    #expect(await rig.eventually { rig.model.glance != nil })
    let spoken = try #require(rig.model.panel).rows.map { $0.spoken(age: "4 min") }
    #expect(spoken.first?.hasPrefix("disks, Disk, 2 times, ") == true)
    #expect(spoken.first?.hasSuffix(", 4 min, open") == true)
    #expect(spoken.last?.hasPrefix("ci, Build, ") == true)
    #expect(spoken.last?.hasSuffix(", 4 min") == true)
    rig.model.stop()
  }

  @Test func anUrgentRowIsReadAsUrgent() async throws {
    let rig = ModelRig()
    try await rig.pipeline.history.append(
      rig.pipeline.message("m", topic: "web", age: 5, title: "Web", priority: .max))
    rig.model.start()
    #expect(await rig.eventually { rig.model.glance != nil })
    let row = try #require(rig.model.panel?.rows.first)
    #expect(row.spoken(age: "4 min").hasSuffix(", 4 min, urgent, open"))
    rig.model.stop()
  }
}
