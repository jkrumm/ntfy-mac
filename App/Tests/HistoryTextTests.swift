import AppKit
import BasaltUITesting
import NtfyAppLogic
import NtfyCore
import SwiftUI
import Testing

/// The shown message's title and text: selecting, its links, its size and finding in it.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct HistoryTextTests {
  private func textView(of host: WindowHost) throws -> NSTextView {
    try #require(host.state.textHandle?.textView)
  }

  private func pointSize(of host: WindowHost) throws -> CGFloat {
    let font = try textView(of: host).textStorage?.attribute(.font, at: 0, effectiveRange: nil)
    return try #require(font as? NSFont).pointSize
  }

  @Test func selectAllCopiesTitleBlankLineAndText() async throws {
    try await WindowHost.run(.history(.long)) { host in
      let detail = try #require(host.model.detail)
      let text = try textView(of: host)
      text.selectAll(nil)
      let board = NSPasteboard(name: NSPasteboard.Name("ntfy-mac-\(UUID().uuidString)"))
      defer { board.releaseGlobally() }
      #expect(text.writeSelection(to: board, types: text.writablePasteboardTypes))
      #expect(board.string(forType: .string) == "\(detail.title)\n\n\(detail.body)")
    }
  }

  /// That a refused address never reaches the opener is the model's test.
  @Test func aLinkThatDoesNotOpenSaysSo() async throws {
    try await WindowHost.run(.history(.formatted)) { host in
      let text = try textView(of: host)
      let place = (text.string as NSString).range(of: "the notes").location
      #expect(text.textStorage?.attribute(.link, at: place, effectiveRange: nil) is URL)
      // The snapshot world's opener opens nothing, so every followed link ends in the strip.
      text.clicked(onLink: URL(filePath: "/etc/hosts"), at: place)
      try await host.wait("the strip") { host.model.actionFailure != nil }
    }
  }

  @Test func theSizeSurvivesANewView() async throws {
    let name = "ntfy-mac-view-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var sizes: [CGFloat] = []
    let target = SnapshotSpec.Target.history(.selected)
    let first = HistoryWindowState(defaults: defaults)
    try await WindowHost.run(target, state: first) { host in
      sizes.append(try pointSize(of: host))
      host.menu.resize { $0.bigger }
      try await host.hosted.settle()
      sizes.append(try pointSize(of: host))
    }
    let second = HistoryWindowState(defaults: defaults)
    try await WindowHost.run(target, state: second) { host in
      sizes.append(try pointSize(of: host))
    }
    #expect(sizes[1] > sizes[0])
    #expect(sizes[2] == sizes[1])
  }

  @Test func escapeInFindReturnsTheFocusToTheText() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      try await host.focus(.list)
      let text = try textView(of: host)
      host.menu.findInMessage()
      try await host.wait("the find field") { host.state.isFindingInMessage }
      #expect(host.menu.enabled == [])
      try host.press(.escape)
      try await host.wait("the text") { host.hosted.window.firstResponder === text }
      #expect(!host.state.isFindingInMessage)
    }
  }

  @Test func findSelectsAWordFurtherDownAndScrollsToIt() async throws {
    try await WindowHost.run(.history(.largest)) { host in
      let text = try textView(of: host)
      let word = (text.string as NSString).range(of: "nights")
      let before = text.visibleRect
      host.menu.findInMessage()
      try await host.wait("the find field") { host.state.isFindingInMessage }
      for character in "nights" {
        let event = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: host.hosted.window.windowNumber, context: nil,
          characters: String(character), charactersIgnoringModifiers: String(character),
          isARepeat: false, keyCode: 0)
        host.hosted.window.sendEvent(try #require(event))
      }
      // The finder takes the typed word on a later turn of the run loop and says nothing when it has.
      // A Return before that finds nothing, so it is pressed until the word is selected: the word is
      // there once, and a further Return stays on it.
      try await host.wait("the match") {
        if text.selectedRange() == word { return true }
        try? host.press(.enter)
        return false
      }
      try await host.wait("the scroll") { text.visibleRect != before }
    }
  }

  @Test(arguments: [HistoryFocus.list, .message])
  func escapeInTheTextGoesBackToTheList(from place: HistoryFocus) async throws {
    try await WindowHost.run(.history(.selected)) { host in
      try await host.focus(place)
      let text = try textView(of: host)
      #expect(host.hosted.window.makeFirstResponder(text))
      try host.press(.escape)
      try await host.wait("the list") {
        host.state.focus == .list && host.hosted.window.firstResponder !== text
      }
      #expect(host.model.selection != nil)
    }
  }

  @Test func anUntitledMessageIsShownOnce() async throws {
    try await WindowHost.run(.history(.busy)) { host in
      await host.model.select(MessageKey(topic: "garden", id: "gar-1"))
      let detail = try #require(host.model.detail)
      #expect(detail.key.id == "gar-1" && !detail.hasTitle)
      try await host.wait("the text alone") {
        host.state.textHandle?.textView?.string == detail.body
      }
    }
  }

  @Test func commandFInTheTextStillSearchesAllMessages() async throws {
    try await WindowHost.run(.history(.selected)) { host in
      let text = try textView(of: host)
      #expect(host.hosted.window.makeFirstResponder(text))
      try host.press(.find, .command)
      try await host.wait("the search field") { host.state.focus == .search }
    }
  }
}
