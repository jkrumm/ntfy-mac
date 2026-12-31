import AppKit
import SwiftUI

extension View {
  /// Calls `action` when the window that holds this view becomes key, and no other window.
  func onOwnWindowKey(_ action: @escaping @MainActor () -> Void) -> some View {
    background(WindowKeyObserver(action: action))
  }
}

private struct WindowKeyObserver: NSViewRepresentable {
  let action: @MainActor () -> Void

  func makeNSView(context: Context) -> KeyObservingView { KeyObservingView(action: action) }

  func updateNSView(_ view: KeyObservingView, context: Context) { view.action = action }
}

private final class KeyObservingView: NSView {
  var action: @MainActor () -> Void

  init(action: @escaping @MainActor () -> Void) {
    self.action = action
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not used") }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
    guard let window else { return }
    center.addObserver(
      self, selector: #selector(windowBecameKey), name: NSWindow.didBecomeKeyNotification,
      object: window)
    // A window that is made key before its content is added sends nothing more.
    if window.isKeyWindow { action() }
  }

  @objc private func windowBecameKey() { action() }
}
