import NtfyCore

/// Decides when a configuration that could not be read is asked for again: after a growing delay,
/// at most once per entry of `delays`, and on every screen unlock while the read is still failing.
/// It only calls `fire`; whoever consumes that signal reloads, so it never runs a reload itself.
public actor ReloadRetry {
  public static let defaultDelays: [Duration] = [
    .seconds(2), .seconds(5), .seconds(15), .seconds(30), .seconds(60),
  ]

  private let clock: any NtfyCore.Clock
  private let delays: [Duration]
  private let fire: @Sendable () -> Void
  private var attempts = 0
  private var failing = false
  private var stopped = false
  private var pending: Task<Void, Never>?

  public init(
    clock: any NtfyCore.Clock, delays: [Duration] = ReloadRetry.defaultDelays,
    fire: @escaping @Sendable () -> Void
  ) {
    self.clock = clock
    self.delays = delays
    self.fire = fire
  }

  /// A read failed and nothing connects. Keeps a delay that is already running.
  public func failed() {
    guard !stopped else { return }
    failing = true
    guard pending == nil, attempts < delays.count else { return }
    let delay = delays[attempts]
    pending = Task {
      do { try await clock.sleep(for: delay) } catch { return }
      elapsed()
    }
  }

  /// The configuration was read, or something connects: a later failure starts over.
  public func succeeded() {
    pending?.cancel()
    pending = nil
    attempts = 0
    failing = false
  }

  /// The user is back, so a Keychain prompt can be answered. Does not count as an attempt.
  public func unlocked() {
    guard failing, !stopped else { return }
    fire()
  }

  public func stop() {
    succeeded()
    stopped = true
  }

  private func elapsed() {
    // `succeeded()` may have run between the end of the sleep and this call.
    guard !Task.isCancelled else { return }
    pending = nil
    attempts += 1
    fire()
  }
}
