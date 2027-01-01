import Foundation
import Synchronization

/// Runs a blocking call on `queue`, off Swift's cooperative pool, and gives up after `limit`. A call
/// that outlives the limit is abandoned (its thread finishes on its own) and answers nil.
func boundedCall<T: Sendable>(
  _ limit: Duration, on queue: DispatchQueue, _ call: @escaping @Sendable () -> T
) async -> T? {
  let wait = DispatchTimeInterval.milliseconds(
    Int(limit.components.seconds * 1000 + limit.components.attoseconds / 1_000_000_000_000_000))
  return await withCheckedContinuation { continuation in
    let once = Once<T?>(continuation)
    queue.async { once.resume(call()) }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + wait) { once.resume(nil) }
  }
}

/// Resumes its continuation at most once, whichever of call and timer comes first.
private final class Once<T: Sendable>: Sendable {
  private let continuation: Mutex<CheckedContinuation<T, Never>?>

  init(_ continuation: CheckedContinuation<T, Never>) {
    self.continuation = Mutex(continuation)
  }

  func resume(_ value: T) {
    let taken = continuation.withLock { state -> CheckedContinuation<T, Never>? in
      defer { state = nil }
      return state
    }
    taken?.resume(returning: value)
  }
}
