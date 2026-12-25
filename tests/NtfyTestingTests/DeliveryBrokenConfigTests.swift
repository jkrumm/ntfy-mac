import Foundation
import NtfyCore
import NtfyTesting
import Testing

/// Behaves like `FileConfigStore` once the file is broken: `load` answers with an empty config,
/// `loadChecked` throws.
private actor BreakableConfigStore: ConfigStore {
  private var config = Config.withoutTimers
  private var broken = false

  func breakFile() { broken = true }

  func load() -> Config { broken ? Config() : config }

  func loadChecked() throws(NtfyError) -> Config {
    if broken { throw .storage("config.json is not valid JSON") }
    return config
  }

  func save(_ config: Config) { self.config = config }

  func update(_ change: @Sendable (inout Config) -> Void) { change(&config) }
}

@Suite struct DeliveryBrokenConfigTests {
  private let rig = DeliveryRig()
  private let store = BreakableConfigStore()
  private let service: DeliveryService

  init() {
    service = DeliveryService(
      poster: rig.poster, history: rig.history, inbox: rig.history, config: store,
      clock: rig.clock, calendar: DeliveryRig.utc)
  }

  private func pause() async {
    let until = rig.clock.now().addingTimeInterval(600)
    await store.update { $0.pausedUntil = until }
  }

  private func receive(_ id: String) async throws {
    let message = rig.message(id)
    try await rig.history.append(message)
    await service.deliver(message)
    await rig.settle()
  }

  @Test func aBrokenFileDoesNotReleaseWhatThePauseHeld() async throws {
    await pause()
    try await receive("a")
    await store.breakFile()
    await service.recheckHold()
    await rig.settle()
    #expect(await rig.poster.attempts == 0)
    await service.shutdown()
  }

  @Test func aPauseSavedWhileNothingWasHeldOutlivesABrokenFile() async throws {
    await pause()
    await service.recheckHold()
    await store.breakFile()
    try await receive("a")
    #expect(await rig.poster.attempts == 0)
    await service.shutdown()
  }
}
