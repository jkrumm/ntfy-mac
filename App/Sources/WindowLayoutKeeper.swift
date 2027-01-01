import AppKit
import SwiftUI

extension View {
  /// Keeps the window's frame and sidebar width under `name` for the next time it opens, also
  /// after a restart. Window restoration stays off, so no window opens by itself.
  func keepsWindowLayout(_ name: String) -> some View {
    background(WindowLayoutKeeper(name: name))
  }
}

private struct WindowLayoutKeeper: NSViewRepresentable {
  let name: String

  func makeNSView(context: Context) -> LayoutKeepingView { LayoutKeepingView(name: name) }

  func updateNSView(_ view: LayoutKeepingView, context: Context) {}
}

private final class LayoutKeepingView: NSView {
  private let name: String

  init(name: String) {
    self.name = name
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not used") }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil else { return }
    // SwiftUI sizes the window and builds the split view after this call.
    Task { @MainActor [weak self] in self?.keep() }
  }

  private func keep() {
    guard let window, let content = window.contentView else { return }
    window.setFrameUsingName(name)
    window.setFrameAutosaveName(name)
    Self.splitView(in: content)?.autosaveName = name + ".sidebar"
  }

  private static func splitView(in view: NSView) -> NSSplitView? {
    if let split = view as? NSSplitView { return split }
    return view.subviews.lazy.compactMap { splitView(in: $0) }.first
  }
}
