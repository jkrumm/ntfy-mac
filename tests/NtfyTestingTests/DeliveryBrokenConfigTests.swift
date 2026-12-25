import Foundation
import NtfyCore
import NtfyTesting
import Testing

@Suite struct DeliveryBrokenConfigTests {
  private let rig = DeliveryRig()
  private let store = InMemoryConfigStore(.withoutTimers)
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
