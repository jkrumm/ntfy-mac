import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyPlatform
import NtfyTesting
import Synchronization
import Testing

/// One Mac: the health record on disk, one run of the app after another, and the notice.
private final class Lines: Sendable {
  private let lines = Mutex<[String]>([])
  func add(_ line: String) { lines.withLock { $0.append(line) } }
  var all: [String] { lines.withLock { $0 } }
}

private struct Rig {
  let url = FileManager.default.temporaryDirectory
    .appending(path: "gap-\(UUID().uuidString)", directoryHint: .isDirectory)
    .appending(path: "health.json")
  /// 2023-11-14 22:13:20 UTC.
  let clock = FakeClock()
  let poster = RecordingNotificationPoster()
  let config = InMemoryConfigStore()
  let notice: GapNotice
  /// What the notice said it did not do.
  let logged = Lines()
  let utc: Calendar

  init() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    utc = calendar
    notice = GapNotice(
      poster: poster, config: config, meeting: ManualMeetingState(), clock: clock,
      calendar: calendar, log: { [logged] in logged.add($0) })
  }

  /// A digest runner that reads the same notice and history as the rig.
  func digestRunner(poster: any NotificationPoster, history: InMemoryHistoryStore)
    -> AwayDigestRunner
  {
    AwayDigestRunner(
      events: ManualSystemEvents(),
      config: InMemoryConfigStore(Config(summary: SummarySettings(enabled: true))),
      inbox: history, poster: poster, record: FakeDigestRecord(), status: nil,
      clock: clock,
      summarizers: SummarizerProvider(
        keys: InMemorySecretStore(), make: { _, _, _, _, _ in nil }, device: { nil }),
      gap: notice,
      calendar: utc)
  }

  func run() async -> HealthRecorder {
    let recorder = HealthRecorder(
      store: FileHealthStore(url: url), usage: ProcessUsageReader(), clock: clock,
      timeZone: utc.timeZone)
    await recorder.start(app: "1.0.0")
    return recorder
  }

  func pass(minutes: Double) { clock.advance(by: .seconds(minutes * 60)) }

  /// What the app does with a status of the stream. Returns the gap it handed to the notice.
  @discardableResult
  func status(_ recorder: HealthRecorder, _ status: ConnectionStatus) async -> HealthGap? {
    let gap = await recorder.connection(status)
    if let gap { await notice.note(gap) }
    return gap
  }

  /// A run that connected and quit.
  func earlierRun() async {
    let recorder = await run()
    await status(recorder, .connected)
    await recorder.end(.quit)
  }

  /// Lets the countdown of a noted gap run out.
  func waitOut() async {
    #expect(await eventually { clock.sleeperCount == 1 })
    clock.advance(by: GapNotice.wait)
  }

  var lastGap: HealthGap? {
    get throws { try FileHealthStore(url: url).load()?.lastGap }
  }

  func message(_ id: String, priority: Priority = .default) -> NtfyMessage {
    NtfyMessage(
      id: id, topic: "ci", time: clock.now(), title: id, body: "body", priority: priority)
  }
}

@Suite struct GapNoticeTests {
  @Test func aLongOutagePostsOneNoticeAfterAMinute() async throws {
    let rig = Rig()
    await rig.earlierRun()
    rig.pass(minutes: 83 * 60)
    let second = await rig.run()
    await rig.status(second, .connecting)
    await second.received([rig.message("a"), rig.message("b")])
    await rig.status(second, .connected)
    #expect(await eventually { rig.clock.sleeperCount == 1 })
    rig.clock.advance(by: .seconds(59))
    #expect(await rig.poster.notices.isEmpty)
    rig.clock.advance(by: .seconds(1))
    #expect(await eventually { await rig.poster.notices.count == 1 })
    #expect(
      await rig.poster.notices == [
        .init(
          title: "ntfy-mac was off",
          body: "ntfy-mac was not receiving for 83 hours, from Tue 14 Nov 22:13 to "
            + "Sat 18 Nov 09:13. 2 messages caught up. Older ones may be gone from the server.")
      ])
    #expect(try rig.lastGap?.caughtUp == 2)
  }

  @Test func aShortAbsenceIsNoGap() async throws {
    let rig = Rig()
    await rig.earlierRun()
    rig.pass(minutes: 20)
    #expect(await rig.status(await rig.run(), .connected) == nil)
    #expect(try rig.lastGap == nil)
  }

  @Test(arguments: [(70.0, false), (130.0, true)])
  func aCrashCountsOnlyAfterTwoHours(minutes: Double, isGap: Bool) async {
    let rig = Rig()
    await rig.status(await rig.run(), .connected)
    rig.pass(minutes: minutes)
    let gap = await rig.status(await rig.run(), .connected)
    #expect((gap != nil) == isGap)
  }

  @Test func aRunThatNeverConnectedDoesNotEndTheGap() async {
    let rig = Rig()
    await rig.earlierRun()
    rig.pass(minutes: 40)
    await (await rig.run()).end(.quit)
    rig.pass(minutes: 55)
    #expect(await rig.status(await rig.run(), .connected) != nil)
  }

  @Test func aMacThatNeverConnectedHasNoGap() async {
    let rig = Rig()
    await (await rig.run()).end(.quit)
    rig.pass(minutes: 300)
    #expect(await rig.status(await rig.run(), .connected) == nil)
  }

  @Test func sleepAloneIsNoGap() async {
    let rig = Rig()
    let recorder = await rig.run()
    await rig.status(recorder, .connected)
    await rig.status(recorder, .paused)
    rig.pass(minutes: 8 * 60)
    await rig.status(recorder, .connecting)
    #expect(await rig.status(recorder, .connected) == nil)
  }

  @Test func offlineWhileAwakePostsOneAndAReconnectDoesNotRepeatIt() async {
    let rig = Rig()
    let recorder = await rig.run()
    await rig.status(recorder, .connected)
    await rig.status(recorder, .offline)
    rig.pass(minutes: 120)
    await rig.status(recorder, .connected)
    await rig.waitOut()
    #expect(await eventually { await rig.poster.notices.count == 1 })
    #expect(
      await rig.poster.notices.first?.body.hasPrefix("ntfy-mac was not receiving for 2 hours,")
        == true)
    await rig.status(recorder, .offline)
    rig.pass(minutes: 5)
    #expect(await rig.status(recorder, .connected) == nil)
  }

  @Test func aDueDigestCarriesTheSentenceAsItsFirstLine() async {
    let rig = Rig()
    let history = InMemoryHistoryStore(clock: rig.clock)
    let digest = rig.digestRunner(poster: rig.poster, history: history)
    await rig.earlierRun()
    rig.pass(minutes: 120)
    // Away long enough for a digest to be due, and over before the connection: a longer wait after
    // it would let the notice's own countdown end first.
    await digest.process(.screenLocked)
    rig.pass(minutes: 70)
    for id in ["a", "b", "c"] {
      let message = rig.message(id, priority: .high)
      _ = try? await history.append(message)
      await history.markNotified(topic: message.topic, id: id, at: rig.clock.now())
    }
    await rig.status(await rig.run(), .connected)
    rig.pass(minutes: 0.5)
    await digest.process(.screenUnlocked)
    let lines = await rig.poster.digests.first?.body.split(separator: "\n") ?? []
    #expect(lines.first?.hasPrefix("ntfy-mac was not receiving for 3 hours,") == true)
    #expect(lines.count > 1)
    // Taken: the countdown is gone.
    #expect(await eventually { rig.clock.sleeperCount == 0 })
    #expect(await rig.poster.notices.isEmpty)
  }

  @Test func aRefusedDigestHandsTheSentenceBackToTheNotice() async {
    let rig = Rig()
    let history = InMemoryHistoryStore(clock: rig.clock)
    let digest = rig.digestRunner(poster: RefusingDigestPoster(), history: history)
    await rig.earlierRun()
    rig.pass(minutes: 120)
    await digest.process(.screenLocked)
    rig.pass(minutes: 70)
    for id in ["a", "b", "c"] {
      let message = rig.message(id, priority: .high)
      _ = try? await history.append(message)
      await history.markNotified(topic: message.topic, id: id, at: rig.clock.now())
    }
    await rig.status(await rig.run(), .connected)
    rig.pass(minutes: 0.5)
    await digest.process(.screenUnlocked)
    // The digest was refused, so the sentence counts down again and is posted on its own.
    await rig.waitOut()
    #expect(await eventually { await rig.poster.notices.count == 1 })
    #expect(
      await rig.poster.notices.first?.body.hasPrefix("ntfy-mac was not receiving for 3 hours,")
        == true)
  }

  @Test func aPausePostsNothingAndKeepsTheGap() async throws {
    let rig = Rig()
    await rig.config.update { $0.pausedUntil = PauseWindow.indefinite }
    await rig.earlierRun()
    rig.pass(minutes: 120)
    await rig.status(await rig.run(), .connected)
    await rig.waitOut()
    #expect(await eventually { rig.logged.all.contains { $0.contains("held back") } })
    #expect(await rig.poster.notices.isEmpty)
    #expect(try rig.lastGap != nil)
  }
}

/// Refuses every digest; the notices are not needed here.
private struct RefusingDigestPoster: NotificationPoster {
  func post(_ content: NotificationContent) async throws(NtfyError) {}
  func postMissedSummary(count: Int, oldestTopic: String, cause: MissedSummaryCause)
    async throws(NtfyError)
  {}
  func postDigest(title: String, body: String, messages: [MessageRef]) async throws(NtfyError) {
    throw .permissionDenied
  }
  func postNotice(title: String, body: String) async throws(NtfyError) {}
  func remove(identifiers: [String]) async {}
  func deliveredIdentifiers() async -> Set<String> { [] }
}
