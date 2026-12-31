import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// A row of the menu bar panel as VoiceOver reads it.
@MainActor @Suite struct PanelRowTests {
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
}
