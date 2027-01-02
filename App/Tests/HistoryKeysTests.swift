import AppKit
import BasaltUITesting
import NtfyAppLogic
import NtfyCore
import Testing

/// The History window's keys: where the focus goes and what may run while a field has it.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)), .ownProcess)
struct HistoryKeysTests {
  private func popover(of host: WindowHost) -> NSWindow? {
    NSApplication.shared.windows.first {
      $0 !== host.hosted.window && $0.isVisible && $0.parent != nil
    }
  }

  @Test func theFocusReturnsFromSearch() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      try await host.focus(.list)
      try await focusReturns(in: host.hosted) {
        host.menu.find()
        try await host.wait("the search field") { host.state.focus == .search }
        host.model.searchText = "disk"
        try await host.hosted.settle()
      } close: {
        // The first Escape clears the text, the second leaves the field.
        try host.press(.escape)
        try await host.wait("an empty search") { host.model.searchText.isEmpty }
        try await host.hosted.settle()
        #expect(host.state.focus == .search)
        try host.press(.escape)
      }
      #expect(host.state.focus == .list)
    }
  }

  @Test func oneEscapeLeavesASearchThatWasErasedByHand() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      try await host.focus(.search)
      host.model.searchText = "disk"
      try await host.hosted.settle()
      host.model.searchText = ""
      try await host.hosted.settle()
      try host.press(.escape)
      try await host.wait("the list") { host.state.focus == .list }
    }
  }

  @Test func theFocusReturnsFromNewMessage() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      try await host.focus(.list)
      try await focusReturns(in: host.hosted) {
        host.state.composing = true
      } close: {
        host.state.composing = false
      }
      try await host.wait("the list") { host.state.focus == .list }
    }
  }

  @Test func theFocusReturnsFromTheTopicEmoji() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      try await host.focus(.list)
      try await focusReturns(in: host.hosted) {
        host.state.emojiTopic = "alerts"
      } close: {
        host.state.emojiTopic = nil
      }
      try await host.wait("the list") { host.state.focus == .list }
    }
  }

  @Test func theFocusReturnsFromTheDeleteQuestion() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      try await host.focus(.list)
      try await focusReturns(in: host.hosted) {
        await host.menu.run(.delete)
        #expect(host.state.deleting != nil)
      } close: {
        host.state.deleting = nil
      }
      try await host.wait("the list") { host.state.focus == .list }
    }
  }

  @Test func commandDeleteInTheSearchFieldDeletesNothing() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      let count = host.model.resultCount
      try await host.focus(.search)
      #expect(host.menu.enabled == [])
      try await host.commandDelete()
      await host.menu.run(.delete)
      try await host.hosted.settle()
      #expect(host.state.deleting == nil)
      #expect(host.model.resultCount == count)
    }
  }

  @Test func commandDeleteInTheNewMessageDeletesNothing() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      let count = host.model.resultCount
      try await host.focus(.list)
      host.model.openComposer()
      host.state.composing = true
      host.model.draft = "words to keep"
      try await host.wait("the popover") { popover(of: host) != nil }
      #expect(host.menu.enabled == [])
      try await host.commandDelete(in: popover(of: host))
      await host.menu.run(.delete)
      try await host.hosted.settle()
      #expect(host.state.deleting == nil)
      #expect(host.model.resultCount == count)
    }
  }

  @Test func returnGoesToTheTextAndASecondReturnSendsNothing() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      let detail = try #require(host.model.detail)
      #expect(detail.actions.contains { $0.kind == "http" && $0.canRun })
      try await host.focus(.list)
      try host.press(.enter)
      try await host.wait("the message text") { host.state.focus == .message }
      try host.press(.enter)
      try await host.hosted.settle()
      #expect(host.model.actionStates.isEmpty)
      #expect(host.state.focus == .message)
      try host.press(.escape)
      try await host.wait("the list") { host.state.focus == .list }
      try host.press(.escape)
      try await host.wait("no selection") { host.model.selection == nil }
    }
  }
}
