import Foundation
import NtfyCore
import Synchronization

/// A clock that only moves when the test says so. Sleepers wake once `advance` passes their deadline.
public final class FakeClock: NtfyCore.Clock {
  fileprivate struct Sleeper {
    let id: UUID
    let deadline: Date
    let continuation: CheckedContinuation<Void, any Error>
  }

  /// A task waiting for the clock to have `count` sleepers; resumed by the sleep that reaches it.
  fileprivate struct SleeperWaiter {
    let count: Int
    let resume: CheckedContinuation<Void, Never>
  }

  fileprivate struct State {
    var now: Date
    var nowReads = 0
    var sleepers: [Sleeper] = []
    var sleeperWaiters: [SleeperWaiter] = []
  }

  fileprivate let state: Mutex<State>

  public init(start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
    state = Mutex(State(now: start))
  }

  /// Number of tasks currently suspended in `sleep`.
  public var sleeperCount: Int { state.withLock { $0.sleepers.count } }

  /// How often `now()` was called; a test waits on it for the moment a task has taken its timestamp.
  public var nowReads: Int { state.withLock { $0.nowReads } }

  /// Returns once at least `count` tasks sleep on the clock. Each sleep that reaches the count
  /// resumes the waiter, so a wait holds under any load; a caller that must not hang bounds it.
  public func waitForSleepers(atLeast count: Int) async {
    await withCheckedContinuation { continuation in
      let reached = state.withLock { state -> Bool in
        if state.sleepers.count >= count { return true }
        state.sleeperWaiters.append(SleeperWaiter(count: count, resume: continuation))
        return false
      }
      if reached { continuation.resume() }
    }
  }

  public func now() -> Date {
    state.withLock {
      $0.nowReads += 1
      return $0.now
    }
  }

  /// The wall clock is set: the time changes and no sleeper wakes, since a sleep measures a span.
  public func jump(by duration: Duration) {
    state.withLock { $0.now = $0.now.addingTimeInterval(duration.timeInterval) }
  }

  public func advance(by duration: Duration) {
    let due = state.withLock { state -> [Sleeper] in
      state.now = state.now.addingTimeInterval(duration.timeInterval)
      let due = state.sleepers.filter { $0.deadline <= state.now }
      state.sleepers.removeAll { $0.deadline <= state.now }
      return due
    }
    for sleeper in due.sorted(by: { $0.deadline < $1.deadline }) {
      sleeper.continuation.resume()
    }
  }

  public func sleep(for duration: Duration) async throws {
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let outcome = register(id: id, duration: duration, continuation: continuation)
        if let outcome { continuation.resume(with: outcome) }
        resumeReachedWaiters()
      }
    } onCancel: {
      let sleeper = state.withLock { state -> Sleeper? in
        guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else { return nil }
        return state.sleepers.remove(at: index)
      }
      sleeper?.continuation.resume(throwing: CancellationError())
    }
  }
}

extension FakeClock {
  /// Resumes the waiters that the sleepers now reach. Only a new sleep can reach one.
  fileprivate func resumeReachedWaiters() {
    let reached = state.withLock { state -> [CheckedContinuation<Void, Never>] in
      let count = state.sleepers.count
      let reached = state.sleeperWaiters.filter { $0.count <= count }
      state.sleeperWaiters.removeAll { $0.count <= count }
      return reached.map(\.resume)
    }
    for resume in reached { resume.resume() }
  }

  /// Parks the continuation, or returns the outcome to resume with right away.
  fileprivate func register(
    id: UUID, duration: Duration, continuation: CheckedContinuation<Void, any Error>
  ) -> Result<Void, any Error>? {
    state.withLock { state in
      if Task.isCancelled { return .failure(CancellationError()) }
      let deadline = state.now.addingTimeInterval(duration.timeInterval)
      if deadline <= state.now { return .success(()) }
      state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
      return nil
    }
  }
}

extension Duration {
  fileprivate var timeInterval: TimeInterval {
    let parts = components
    return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
  }
}
