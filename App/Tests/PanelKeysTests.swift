import AppKit
import NtfyAppLogic
import NtfyCore
import Testing

/// The panel driven with key events, from the window to what the app does.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct PanelKeysTests {
  @Test func downAndReturnOpenTheFirstMessageOnce() async throws {
    try await PanelHost.run(.open) { panel in
      let first = try #require(panel.rows.first)
      try panel.press(.down, .enter)
      #expect(panel.world.windows.request?.serial == 1)
      try await panel.wait { panel.calls.opened == [.history] }
      #expect(panel.world.windows.takeSelection() == first.newest)
      #expect(panel.calls.closed == 1)
    }
  }

  @Test func commandCommaOpensSettingsAndClosesThePanel() async throws {
    try await PanelHost.run(.open) { panel in
      try panel.press(.settings)
      #expect(panel.calls.opened == [.settings])
      #expect(panel.calls.closed == 1)
    }
  }

  @Test func returnWithoutAChoiceDoesNothing() async throws {
    try await PanelHost.run(.open) { panel in
      try panel.press(.enter)
      #expect(panel.world.windows.request == nil)
      #expect(panel.calls.closed == 0)
    }
  }

  @Test func doneFinishesTheRowUnopenedAndChoosesTheNext() async throws {
    try await PanelHost.run(.open) { panel in
      let rows = panel.rows
      let first = try #require(rows.first)
      let second = try #require(rows.dropFirst().first)
      try panel.press(.down, .done)
      try await panel.wait { panel.rows.first { $0.id == first.id }?.group.state != .open }
      #expect(panel.world.windows.request == nil)

      try panel.press(.enter)
      #expect(panel.world.windows.takeSelection() == second.newest)
    }
  }

  @Test func oneAnswersTheChosenQuestionAndTakesItOffTheList() async throws {
    try await PanelHost.run(.question) { panel in
      let question = try #require(panel.rows.first)
      try #require(question.buttons(at: Date()).map(\.label) == ["Yes", "No"])
      try panel.press(.down, .one)
      try await panel.wait { !panel.rows.contains { $0.id == question.id } }
      #expect(panel.world.windows.request == nil)
    }
  }

  @Test func theArrowsAndReturnTakeAPauseOption() async throws {
    try await PanelHost.run(.open) { panel in
      try panel.press(.pause, .down, .enter)
      try await panel.wait { panel.world.app.pausedUntil != nil }
      // Down from "Until 8:00", which is chosen first.
      #expect(panel.world.app.pausedUntil.map(PauseWindow.isIndefinite) == true)
      #expect(panel.world.windows.request == nil)
    }
  }

  @Test func escapeClosesTheOptionsThenTheChoiceThenThePanel() async throws {
    try await PanelHost.run(.open) { panel in
      try panel.press(.down, .pause, .escape, .escape)
      #expect(panel.calls.closed == 0)
      try panel.press(.escape)
      #expect(panel.calls.closed == 1)
    }
  }

  /// macOS reads this setting for the whole user, so a test cannot turn it on for itself.
  @Test(
    .enabled("System Settings > Keyboard > Keyboard navigation is off for this user") {
      await MainActor.run { NSApplication.shared.isFullKeyboardAccessEnabled }
    })
  func tabReachesEveryButton() async throws {
    try await PanelHost.run(.open) { panel in
      let names = panel.controls.map(\.name)
      var reached: Set<String> = []
      for _ in 0...names.count {
        try panel.press(.tab)
        try await panel.hosted.settle(for: .milliseconds(50))
        reached.formUnion(panel.controls.filter(\.isFocused).map(\.name))
      }
      #expect(Set(names).subtracting(reached) == [])
    }
  }
}
