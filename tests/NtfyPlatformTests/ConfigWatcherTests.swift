import Foundation
import NtfyCore
import NtfyTesting
import Testing

@testable import NtfyPlatform

private actor SignalCounter {
  private(set) var value = 0
  private var waiters: [(target: Int, resume: CheckedContinuation<Void, Never>)] = []

  func increment() {
    value += 1
    let ready = waiters.filter { $0.target <= value }
    waiters.removeAll { $0.target <= value }
    for waiter in ready { waiter.resume.resume() }
  }

  /// Returns once `value` has reached `target`: waits for the signal, not for a clock.
  func reached(_ target: Int) async {
    guard value < target else { return }
    await withCheckedContinuation { waiters.append((target, $0)) }
  }
}

/// A debounce timer that never fires by itself: holds what the watch scheduled.
private final class HeldTimer: @unchecked Sendable {
  private let lock = NSLock()
  private var held: [(queue: DispatchQueue, item: DispatchWorkItem)] = []
  /// Counts the schedules, so the test awaits one without a clock.
  let scheduled = SignalCounter()

  private var snapshot: [(queue: DispatchQueue, item: DispatchWorkItem)] { lock.withLock { held } }

  var items: [DispatchWorkItem] { snapshot.map(\.item) }

  func schedule(_ queue: DispatchQueue, _: DispatchTimeInterval, _ item: DispatchWorkItem) {
    lock.withLock { held.append((queue, item)) }
    Task { await scheduled.increment() }
  }

  /// Closes the window: runs the newest held item on the watch's queue. Run there, an event that
  /// arrives now cannot cancel it half way; the items before it were cancelled by their successors.
  func fire() {
    guard let queue = snapshot.last?.queue else { return }
    queue.sync { snapshot.last?.item.perform() }
  }
}

/// One consumer per watch; counts the signals it sees.
private struct Watch {
  let counter = SignalCounter()
  let consumer: Task<Void, Never>

  init(file: URL, debounce: Duration = .milliseconds(50)) {
    self.init(ConfigWatcher(file: file, debounce: debounce))
  }

  init(_ watcher: ConfigWatcher) {
    let stream = watcher.changes()
    let counter = counter
    consumer = Task { for await _ in stream { await counter.increment() } }
  }
}

@Suite(.serialized) struct ConfigWatcherTests {
  @Test func signalsAfterAnAtomicSave() async throws {
    let dir = TempDirectory()
    let path = dir.file("config.json")
    try dir.write(#"{"url":"https://a.example.com"}"#, to: "config.json")
    let watch = Watch(file: path)
    defer { watch.consumer.cancel() }
    try await FileConfigStore(url: path).save(Config(url: "https://b.example.com"))
    #expect(await eventually { await watch.counter.value >= 1 })
  }

  @Test func signalsWhenTheFileIsFirstCreatedInAMissingDirectory() async throws {
    let dir = TempDirectory()
    let path = dir.file("fresh/config.json")
    let watch = Watch(file: path)
    defer { watch.consumer.cancel() }
    try await FileConfigStore(url: path).save(Config(url: "https://b.example.com"))
    #expect(await eventually { await watch.counter.value >= 1 })
  }

  @Test func unrelatedFilesStayQuiet() async throws {
    let dir = TempDirectory()
    let path = dir.file("config.json")
    try dir.write("{}", to: "config.json")
    let watch = Watch(file: path)
    defer { watch.consumer.cancel() }
    try dir.write("x", to: "other.txt")
    // No signal can be awaited for an absence: give the debounce several windows to misfire.
    try await Task.sleep(for: .milliseconds(300))
    #expect(await watch.counter.value == 0)
    // The watch is alive: a real change still comes through.
    try await FileConfigStore(url: path).save(Config(url: "https://n.example.com"))
    #expect(await eventually { await watch.counter.value == 1 })
  }

  @Test func burstOfWritesCollapsesToOneSignal() async throws {
    let dir = TempDirectory()
    let path = dir.file("config.json")
    try dir.write("{}", to: "config.json")
    let timer = HeldTimer()
    let watch = Watch(
      ConfigWatcher(file: path, debounce: .milliseconds(200), schedule: timer.schedule))
    defer { watch.consumer.cancel() }
    let store = FileConfigStore(url: path)
    for index in 0..<5 {
      let seen = await timer.scheduled.value
      try await store.save(Config(url: "https://n\(index).example.com"))
      // Waits for a schedule after this point, not a clock; finishes only guards against a hang.
      #expect(await finishes { await timer.scheduled.reached(seen + 1) })
    }
    // Every later event restarted the window: only the newest item is still due.
    #expect(timer.items.dropLast().allSatisfy { $0.isCancelled })
    timer.fire()
    // Waits on the signal itself; `finishes` only guards against a hang (30 s, never reached healthy).
    #expect(await finishes { await watch.counter.reached(1) })
    #expect(await watch.counter.value == 1)
  }

  @Test func cancellingTheConsumerEndsIterationAndReleasesDescriptors() async throws {
    let dir = TempDirectory()
    let path = dir.file("config.json")
    let releases = SignalCounter()
    let count = 30
    let watcher = ConfigWatcher(file: path, debounce: .milliseconds(50)) {
      Task { await releases.increment() }
    }
    var consumers: [Task<Void, Never>] = []
    for _ in 0..<count {
      let stream = watcher.changes()
      consumers.append(Task { for await _ in stream {} })
    }
    for consumer in consumers { consumer.cancel() }
    for consumer in consumers { await consumer.value }
    // Every watch reports its descriptor closed.
    #expect(await eventually { await releases.value == count })
  }
}
