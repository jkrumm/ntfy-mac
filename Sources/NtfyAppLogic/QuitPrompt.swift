import Foundation
import NtfyCore

/// The question before a quit: with the app gone no alert arrives, so a user's quit offers a pause
/// until the morning instead.
public enum QuitPrompt {
  /// Who asked the app to terminate.
  public enum Origin: Sendable, Hashable {
    /// The menu row or Cmd-Q.
    case user
    /// Another process sent the quit Apple event: logout, restart, shutdown, Homebrew, Sparkle.
    case appleEvent
    /// The updater is about to install.
    case update

    public init(isUpdating: Bool, isQuitAppleEvent: Bool) {
      self = isUpdating ? .update : isQuitAppleEvent ? .appleEvent : .user
    }

    /// Only the user is asked: a question must never hold up a shutdown or an update.
    public var asks: Bool { self == .user }

    /// How the health record names a quit of this origin.
    public var endOfRun: HealthRun.End {
      switch self {
      case .user: .quit
      case .appleEvent: .system
      case .update: .update
      }
    }
  }

  public enum Choice: Sendable, Hashable {
    case pause, quit, cancel
  }

  public enum Outcome: Sendable, Hashable {
    case terminate
    case keepRunning
    /// The pause was chosen and could not be saved; the app keeps running.
    case pauseNotSaved
  }

  /// Carries out the choice. A pause that already lasts past the next morning stays as it is.
  public static func perform(
    _ choice: Choice, config: any ConfigStore, clock: any NtfyCore.Clock,
    calendar: Calendar = .current
  ) async -> Outcome {
    switch choice {
    case .quit: return .terminate
    case .cancel: return .keepRunning
    case .pause:
      let morning = PauseChoice.untilMorning.end(from: clock.now(), calendar: calendar)
      do throws(NtfyError) {
        try await config.update { $0.pausedUntil = max($0.pausedUntil ?? morning, morning) }
      } catch {
        return .pauseNotSaved
      }
      return .keepRunning
    }
  }
}
