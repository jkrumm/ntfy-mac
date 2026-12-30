import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

@Suite struct QuitPromptTests {
  private let clock = FakeClock()
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
    return calendar
  }()

  /// 2023-11-15T08:00:00Z, the first 08:00 after the fake clock's start (22:13:20Z the day before).
  private let morning = Date(timeIntervalSince1970: 1_700_035_200)

  private func perform(
    _ choice: QuitPrompt.Choice, on config: any ConfigStore
  ) async -> QuitPrompt.Outcome {
    await QuitPrompt.perform(choice, config: config, clock: clock, calendar: calendar)
  }

  @Test func onlyTheUserIsAsked() {
    #expect(QuitPrompt.Origin(isUpdating: false, isQuitAppleEvent: false).asks)
    #expect(!QuitPrompt.Origin(isUpdating: false, isQuitAppleEvent: true).asks)
    #expect(!QuitPrompt.Origin(isUpdating: true, isQuitAppleEvent: false).asks)
    #expect(!QuitPrompt.Origin(isUpdating: true, isQuitAppleEvent: true).asks)
  }

  @Test func pauseHoldsUntilTheNextMorningAndDoesNotTerminate() async throws {
    let store = InMemoryConfigStore()
    #expect(await perform(.pause, on: store) == .keepRunning)
    #expect(await store.load().pausedUntil == morning)
  }

  @Test func pauseExtendsAShorterPause() async throws {
    let store = InMemoryConfigStore(Config(pausedUntil: clock.now().addingTimeInterval(600)))
    #expect(await perform(.pause, on: store) == .keepRunning)
    #expect(await store.load().pausedUntil == morning)
  }

  @Test(arguments: [PauseWindow.indefinite, Date(timeIntervalSince1970: 1_700_100_000)])
  func aLongerPauseStays(until: Date) async throws {
    let store = InMemoryConfigStore(Config(pausedUntil: until))
    #expect(await perform(.pause, on: store) == .keepRunning)
    #expect(await store.load().pausedUntil == until)
  }

  @Test func quitTerminatesAndWritesNothing() async throws {
    let store = InMemoryConfigStore()
    #expect(await perform(.quit, on: store) == .terminate)
    #expect(await store.load() == Config())
  }

  @Test func cancelDoesNeither() async throws {
    let store = InMemoryConfigStore()
    #expect(await perform(.cancel, on: store) == .keepRunning)
    #expect(await store.load() == Config())
  }

  @Test func aPauseThatCannotBeSavedDoesNotTerminate() async {
    #expect(await perform(.pause, on: UnwritableConfigStore()) == .pauseNotSaved)
  }
}

private struct UnwritableConfigStore: ConfigStore {
  func load() throws(NtfyError) -> Config { Config() }
  func save(_ config: Config) throws(NtfyError) { throw .storage("read-only") }
  func update(_ change: @Sendable (inout Config) -> Void) throws(NtfyError) {
    throw .storage("read-only")
  }
}
