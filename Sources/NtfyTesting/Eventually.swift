/// Polls `condition` between yields until it holds or `timeout` of wall-clock time has passed;
/// the result says which. The deadline is generous, so a starved runner does not fail a test, and
/// a test that waits for something that never comes fails instead of hanging. Runs on the
/// caller's actor, so a main-actor condition can read main-actor state.
public func eventually(
  timeout: Duration = .seconds(30), isolation: isolated (any Actor)? = #isolation,
  _ condition: () async -> Bool
) async -> Bool {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await condition() { return true }
    await Task.yield()
  }
  return await condition()
}
