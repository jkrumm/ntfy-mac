/// Polls `condition` until it holds or `timeout` of wall-clock time has passed;
/// the result says which. The deadline is generous, so a starved runner does not fail a test, and
/// a test that waits for something that never comes fails instead of hanging. Runs on the
/// caller's actor, so a main-actor condition can read main-actor state.
public func eventually(
  timeout: Duration = .seconds(30), isolation: isolated (any Actor)? = #isolation,
  _ condition: () async -> Bool
) async -> Bool {
  let deadline = ContinuousClock.now + timeout
  var yields = 1_000
  while ContinuousClock.now < deadline {
    if await condition() { return true }
    // Yields first, so what only needs a turn is seen at once. Then sleeps: spinning holds a
    // cooperative-pool thread for the whole timeout, and on a 3-core runner that starved every
    // dispatch queue and stalled the test process.
    if yields > 0 {
      yields -= 1
      await Task.yield()
    } else {
      try? await Task.sleep(for: .milliseconds(1))
    }
  }
  return await condition()
}

/// Runs `work` and reports whether it finished within `limit`, so a hang fails the test instead of
/// stalling the suite. The default limit is as generous as `eventually`'s, for the same starved runner.
/// Neither side is awaited: a task group would wait for a child that ignores
/// cancellation, as a lost continuation does.
public func finishes(
  within limit: Duration = .seconds(30), _ work: @escaping @Sendable () async -> Void
) async -> Bool {
  let (results, result) = AsyncStream<Bool>.makeStream()
  let worker = Task {
    await work()
    result.yield(true)
  }
  let timer = Task {
    try? await Task.sleep(for: limit)
    result.yield(false)
  }
  defer {
    worker.cancel()
    timer.cancel()
  }
  var iterator = results.makeAsyncIterator()
  return await iterator.next() ?? false
}
