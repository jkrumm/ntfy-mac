import AppKit
import BasaltUITesting
import NtfyAppLogic
import NtfyCore
import Observation
import SwiftUI
import Testing

/// What the panel asked for outside itself.
@MainActor @Observable
final class PanelCalls {
  var opened: [AppWindow] = []
  var closed = 0
}

/// The menu bar panel over a snapshot world, in an offscreen window that takes real key events.
@MainActor
struct PanelHost {
  let world: SnapshotWorld
  let calls = PanelCalls()
  let hosted: HostedView

  /// Runs `body` with the panel as the app shows it, or with `content` in its place.
  static func run(
    _ scenario: PopoverScenario, content: ((SnapshotWorld) -> AnyView)? = nil,
    _ body: (PanelHost) async throws -> Void
  ) async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appending(
      path: "ntfy-mac-view-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let world = try await SnapshotWorld(
      SnapshotWorldOptions(for: .popover(scenario)), root: root)
    let panel = PanelHost(world: world, content: content)
    defer { panel.hosted.close() }
    do {
      try await panel.hosted.settle()
      try await body(panel)
    } catch {
      await world.stop()
      throw error
    }
    await world.stop()
  }

  private init(world: SnapshotWorld, content: ((SnapshotWorld) -> AnyView)?) {
    self.world = world
    let calls = calls
    let view =
      content?(world)
      ?? AnyView(
        MenuBarContent(
          model: world.app, windows: world.windows,
          coordinator: WindowCoordinator(onClose: { _ in }, opening: { calls.opened.append($0) }),
          updates: UpdateMenuModel(), close: { calls.closed += 1 }))
    hosted = HostedView(view, width: MenuBarContent.width, height: 480)
  }

  var rows: [PanelRow] { world.app.panel?.rows ?? [] }

  // MARK: Keys

  /// Sends the key as AppKit delivers it: through the app, whose monitors see it first.
  func press(_ keys: TestKey...) throws {
    for key in keys {
      let event = try key.event(in: hosted.window)
      // The app hands an event on to the window that is really key, which an offscreen one is not.
      if key == .tab {
        hosted.window.sendEvent(event)
      } else {
        NSApplication.shared.sendEvent(event)
      }
    }
  }

  /// Waits for observed state to say so.
  func wait(until isTrue: @MainActor () -> Bool) async throws {
    while !isTrue() {
      let (changes, change) = AsyncStream<Void>.makeStream()
      withObservationTracking {
        _ = isTrue()
      } onChange: {
        change.finish()
      }
      for await _ in changes {}
      try Task.checkCancellation()
    }
  }

  // MARK: Accessibility

  struct Control: Equatable {
    let name: String
    let value: String
    let isFocused: Bool
  }

  func findings() throws -> [AccessibilityFinding] {
    try hosted.findingsWithoutSystemParts()
  }

  /// The buttons and links as VoiceOver finds them, in its order.
  var controls: [Control] {
    var found: [Control] = []
    func walk(_ element: NSObject) {
      let role = element.answer("accessibilityRole") as? String
      if role == NSAccessibility.Role.button.rawValue || role == NSAccessibility.Role.link.rawValue
      {
        found.append(
          Control(
            name: ["accessibilityLabel", "accessibilityTitle"]
              .compactMap { element.answer($0) as? String }.first { !$0.isEmpty } ?? "",
            value: element.answer("accessibilityValue") as? String ?? "",
            isFocused: element.answer("isAccessibilityFocused") as? Bool ?? false))
      }
      for child in element.answer("accessibilityChildren") as? [NSObject] ?? [] { walk(child) }
    }
    if let content = hosted.window.contentView { walk(content) }
    return found
  }
}

extension NSObject {
  /// SwiftUI's accessibility elements answer the selectors without declaring the protocol.
  fileprivate func answer(_ key: String) -> Any? {
    responds(to: Selector(key)) ? value(forKey: key) : nil
  }
}
