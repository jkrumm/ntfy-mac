import AppKit
import NtfyAppLogic
import SwiftUI

extension View {
  /// Hands the keys the menu bar panel knows to `action` while its window is key, wherever the
  /// focus is. Every other key goes on as usual.
  func onPanelKey(_ action: @escaping @MainActor (PanelKey) -> Void) -> some View {
    background(PanelKeyMonitor(action: action))
  }
}

/// `MenuBarExtra` has no call to close its panel.
@MainActor
enum PanelWindow {
  /// Clicks the menu bar item, as the user would. Closing or hiding the window itself leaves the item
  /// switched on, and the next click then only switches it off.
  static func close() {
    for window in NSApp.windows {
      guard let button = statusButton(in: window.contentView) else { continue }
      return button.performClick(nil)
    }
  }

  private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
    guard let view else { return nil }
    if let button = view as? NSStatusBarButton { return button }
    return view.subviews.lazy.compactMap { statusButton(in: $0) }.first
  }
}

private struct PanelKeyMonitor: NSViewRepresentable {
  let action: @MainActor (PanelKey) -> Void

  func makeNSView(context: Context) -> PanelKeyView { PanelKeyView(action: action) }

  func updateNSView(_ view: PanelKeyView, context: Context) { view.action = action }

  static func dismantleNSView(_ view: PanelKeyView, coordinator: ()) { view.stop() }
}

private final class PanelKeyView: NSView {
  var action: @MainActor (PanelKey) -> Void
  private var monitor: Any?

  init(action: @escaping @MainActor (PanelKey) -> Void) {
    self.action = action
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not used") }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    stop()
    guard window != nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.takes(event) else { return event }
      return nil
    }
  }

  func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }

  private func takes(_ event: NSEvent) -> Bool {
    guard let window, event.window === window else { return false }
    let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
    let isShifted = held == [.command, .shift]
    let isCommand = held == .command || isShifted
    guard held.isEmpty || isCommand else { return false }
    // With Command a layout without Latin letters still types them.
    let characters =
      isCommand
      ? event.characters(byApplyingModifiers: .command) : event.charactersIgnoringModifiers
    guard let key = PanelKey(characters ?? "", command: isCommand, shift: isShifted) else {
      return false
    }
    // A held key moves through the rows; it does not repeat an action.
    if !event.isARepeat || key == .arrowUp || key == .arrowDown { action(key) }
    return true
  }
}
