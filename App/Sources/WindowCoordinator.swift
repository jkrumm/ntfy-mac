import AppKit
import BasaltApp
import NtfyAppLogic
import SwiftUI

extension NSApplication {
  /// Brings the app in front of the one the user is in, for a question or a window that does not go
  /// through BasaltApp's `open(id:)` (Sparkle's window is one); `open(id:)` does this itself. After
  /// the menu bar panel was used by keyboard, `activate()` alone can leave another app in front.
  func comeForward() { activate(ignoringOtherApps: true) }
}

/// ntfy-mac's side of its windows: the requests from outside SwiftUI (a notification click, a
/// second launch) that come through `WindowRouter`, and what closing a window means here.
///
/// Opening, bringing forward and the Dock icon are BasaltApp's: a request made before `install`
/// waits there, and the app is a regular (Dock) app while a window is open or minimised.
@MainActor
final class WindowCoordinator {
  private let windows = BasaltApp.WindowCoordinator()
  private var closing: Task<Void, Never>?
  private let onClose: (AppWindow) -> Void
  private let opening: ((AppWindow) -> Void)?

  /// `onClose` is called with each of our windows that closes. `opening` takes the place of
  /// opening the window, for tests.
  init(onClose: @escaping (AppWindow) -> Void, opening: ((AppWindow) -> Void)? = nil) {
    self.onClose = onClose
    self.opening = opening
    closing = Task { [weak self] in
      let closes = NotificationCenter.default.notifications(named: NSWindow.willCloseNotification)
      for await note in closes {
        let window = note.object as? NSWindow
        self?.willClose(window)
      }
    }
  }

  deinit { closing?.cancel() }

  /// `openWindow` only exists inside SwiftUI, so a view that is there from the start hands it over.
  func install(_ openWindow: OpenWindowAction) {
    windows.install(openWindow)
  }

  /// Takes the router's pending request, if any, and shows its window.
  func fulfil(_ router: WindowRouter) {
    guard let request = router.request else { return }
    router.consume(request)
    show(request.window)
  }

  func show(_ window: AppWindow) {
    if let opening { return opening(window) }
    windows.open(id: window.rawValue)
  }

  private func willClose(_ window: NSWindow?) {
    guard let window,
      let closed = AppWindow.allCases.first(where: {
        $0.rawValue == window.identifier?.rawValue || $0.title == window.title
      })
    else { return }
    onClose(closed)
  }
}
