import AppKit
import BasaltUITesting
import NtfyAppLogic
import NtfyCore
import SwiftUI
import Testing

/// A window of the snapshot plan, offscreen, driven with key events. For History it hands out the window's state.
@MainActor
struct WindowHost {
  let world: SnapshotWorld
  let state: HistoryWindowState
  let hosted: HostedView

  static func run(
    _ target: SnapshotSpec.Target, state: HistoryWindowState? = nil,
    _ body: (WindowHost) async throws -> Void
  ) async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appending(
      path: "ntfy-mac-view-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let world = try await SnapshotWorld(SnapshotWorldOptions(for: target), root: root)
    let host = WindowHost(
      world: world, target: target, state: state ?? HistoryWindowState(defaults: nil))
    defer { host.hosted.close() }
    do {
      try await host.hosted.settleUntilStill()
      SnapshotViews.startFromAll(target, world: world)
      await SnapshotViews.prepare(target, world: world)
      try await host.hosted.settleUntilStill()
      try await body(host)
    } catch {
      await world.stop()
      throw error
    }
    await world.stop()
  }

  private init(world: SnapshotWorld, target: SnapshotSpec.Target, state: HistoryWindowState) {
    self.world = world
    self.state = state
    if target == .history(.largest) { state.textSize = .largest }
    let window = target.window ?? .history
    let view = SnapshotViews.content(for: target, world: world, history: state)
    hosted = HostedView(
      view, width: CGFloat(window.defaultSize.width), height: CGFloat(window.defaultSize.height))
  }

  var model: HistoryModel { world.history }

  /// The Message menu as the front window would publish it now.
  var menu: HistoryCommandTarget { HistoryCommandTarget(model: model, state: state) }

  /// Waits, a little at a time, for what the views do after an event.
  func wait(_ what: String, until done: () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    while !done() {
      let responder =
        hosted.window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing"
      try #require(
        clock.now < deadline,
        "still waiting: \(what); focus \(String(describing: state.focus)), responder \(responder)"
      )
      try await hosted.settle(for: .milliseconds(50))
    }
  }

  /// Puts the keyboard somewhere and waits for the window to say so.
  func focus(_ place: HistoryFocus) async throws {
    state.requestedFocus = place
    try await wait("focus on \(place)") { state.focus == place }
  }

  // MARK: Keys

  /// To the window or what hangs on it, as the focused view gets it.
  func press(
    _ key: TestKey, _ modifiers: NSEvent.ModifierFlags = [], in target: NSWindow? = nil
  ) throws {
    let window = target ?? hosted.window
    let event = try key.event(modifiers, in: window)
    if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
  }

  /// Cmd-Delete as AppKit orders it: the menu first, when its entry is on, else whatever has the keyboard.
  func commandDelete(in target: NSWindow? = nil) async throws {
    if menu.enabled.contains(.delete) {
      await menu.run(.delete)
    } else {
      try press(.delete, .command, in: target)
    }
  }
}

extension HostedView {
  /// What the library's walk finds wrong, without the parts of AppKit's own controls, unnamed in
  /// every app: a scroll bar's arrows and a date field's stepper. Both go before the walk.
  func findingsWithoutSystemParts() throws -> [AccessibilityFinding] {
    func strip(_ view: NSView) {
      if let scroll = view as? NSScrollView {
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
      }
      if let date = view as? NSDatePicker { date.datePickerStyle = .textField }
      view.subviews.forEach(strip)
    }
    if let content = window.contentView { strip(content) }
    return try accessibilityFindings(in: self)
  }
}
