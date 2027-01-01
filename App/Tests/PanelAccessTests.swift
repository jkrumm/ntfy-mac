import NtfyAppLogic
import Testing

/// The panel as VoiceOver finds it, in every state the snapshots draw.
@MainActor @Suite(.serialized)
struct PanelAccessTests {
  nonisolated static let scenarios = SnapshotPlan.specs.compactMap { spec -> PopoverScenario? in
    if case .popover(let scenario) = spec.target { scenario } else { nil }
  }

  @Test(.timeLimit(.minutes(1)), arguments: scenarios)
  func everyControlHasANameAndIsLargeEnough(_ scenario: PopoverScenario) async throws {
    try await PanelHost.run(
      scenario, content: { SnapshotViews.content(for: .popover(scenario), world: $0) },
      { panel in
        let findings = try panel.findings()
        #expect(findings == [])

        let names = panel.controls.map(\.name)
        let titles = panel.rows.map(\.title)
        // Done names what it finishes, once for each row.
        #expect(
          names.filter { $0.hasPrefix("Done: ") }.sorted() == titles.map { "Done: \($0)" }.sorted())
        // A row is one element: topic first, or for a question its headline first.
        for row in panel.rows {
          let topicFirst = "\(row.group.topic), \(row.title), "
          let headlineFirst = "\(row.title), "
          let count = names.filter { $0.hasPrefix(topicFirst) || $0.hasPrefix(headlineFirst) }.count
          #expect(count == 1, "\(topicFirst)")
        }
      })
  }

  @Test(.timeLimit(.minutes(1)))
  func thePauseButtonSaysWhetherItsOptionsAreOpen() async throws {
    for (scenario, value) in [(PopoverScenario.open, "Collapsed"), (.options, "Expanded")] {
      try await PanelHost.run(
        scenario, content: { SnapshotViews.content(for: .popover(scenario), world: $0) },
        { panel in
          #expect(panel.controls.first { $0.name == "Pause" }?.value == value)
        })
    }
  }
}
