import Foundation
import NtfyCore
import Observation

/// The windows the app can show.
public enum AppWindow: String, Sendable, Hashable, CaseIterable {
  case history, settings, onboarding
}

/// Asks the UI to show a window, and which message the History window should select. Anyone on
/// the main actor (the notification click presenter, the second-launch handler) asks; the
/// SwiftUI side observes `request`, opens the window and calls `consume`.
@MainActor @Observable
public final class WindowRouter {
  public struct Request: Sendable, Hashable {
    public let window: AppWindow
    /// Distinguishes two requests for the same window, so each one is observed.
    public let serial: Int
  }

  /// The newest request nobody has consumed yet.
  public private(set) var request: Request?
  /// The message the History window should select when it appears; the window clears it with
  /// `takeSelection()` once it applied it.
  public private(set) var pendingSelection: MessageKey?
  /// The messages of a clicked digest the History window should list; the window clears them with
  /// `takeDigest()`.
  public private(set) var pendingDigest: [MessageRef]?
  /// The Settings section to show when the window appears or comes forward; the window clears it
  /// with `takeSettingsSection()`.
  public private(set) var pendingSettingsSection: SettingsSection?
  @ObservationIgnored private var serial = 0

  public init() {}

  public func showHistory(selecting key: MessageKey? = nil) {
    if let key {
      pendingSelection = key
      pendingDigest = nil
    }
    post(.history)
  }

  /// A click on a digest. The newest click wins over a selection not yet taken.
  public func showHistory(digest messages: [MessageRef]) {
    pendingDigest = messages
    pendingSelection = nil
    post(.history)
  }

  public func showSettings(section: SettingsSection? = nil) {
    if let section { pendingSettingsSection = section }
    post(.settings)
  }

  public func showOnboarding() { post(.onboarding) }

  /// Handles a reopen of the running app (Dock icon, Spotlight, Finder, Launchpad): with a window
  /// already visible it only comes to the front, otherwise History is asked for. Returns whether
  /// AppKit should do its default (front the visible windows).
  public func reopen(hasVisibleWindows: Bool) -> Bool {
    guard !hasVisibleWindows else { return true }
    showHistory()
    return false
  }

  /// Marks `request` as handled; a newer request stays.
  public func consume(_ handled: Request) {
    if request == handled { request = nil }
  }

  /// Returns the pending selection and clears it.
  public func takeSelection() -> MessageKey? {
    defer { pendingSelection = nil }
    return pendingSelection
  }

  /// Returns the pending digest and clears it.
  public func takeDigest() -> [MessageRef]? {
    defer { pendingDigest = nil }
    return pendingDigest
  }

  /// Returns the pending Settings section and clears it.
  public func takeSettingsSection() -> SettingsSection? {
    defer { pendingSettingsSection = nil }
    return pendingSettingsSection
  }

  private func post(_ window: AppWindow) {
    serial += 1
    request = Request(window: window, serial: serial)
  }
}
