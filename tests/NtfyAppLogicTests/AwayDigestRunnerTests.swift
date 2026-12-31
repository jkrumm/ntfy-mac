import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyPlatform
import NtfyTesting
import Testing

/// The health record's two moments, in memory.
actor FakeDigestRecord: DigestRecording {
  var lastLook: Date?
  private(set) var lastDigest: Date?

  func looked(at date: Date) { lastLook = date }
  func lastSeen() -> Date? { [lastDigest, lastLook].compactMap { $0 }.max() }
  func digestSettled(at date: Date) { lastDigest = date }
}

struct DigestRig {
  let clock = FakeClock()
  let history: InMemoryHistoryStore
  let config: InMemoryConfigStore
  let poster = RecordingNotificationPoster()
  let events = ManualSystemEvents()
  let runner: AwayDigestRunner
  let meeting = ManualMeetingState()
  let record = FakeDigestRecord()
  let summaryKeys = InMemorySecretStore(token: "door")

  init(
    summary: SummarySettings = SummarySettings(
      enabled: true, endpoint: "https://gw.example.com/anthropic"),
    status: AwayDigestRunner.StatusSource? = nil,
    model: any MessageSummarizing = ScriptedSummarizer(.success("The build is slow."))
  ) {
    history = InMemoryHistoryStore(clock: clock)
    config = InMemoryConfigStore(Config(summary: summary))
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    runner = AwayDigestRunner(
      events: events, config: config, inbox: history,
      poster: poster, record: record, status: status, clock: clock,
      summarizers: SummarizerProvider(
        keys: summaryKeys, make: { _, _, _, _, _ in model }, device: { nil }),
      meeting: meeting,
      calendar: utc)
  }

  /// A message that was stored and still waits to be shown.
  func queue(_ id: String, topic: String = "ci", priority: Int = 3, title: String? = nil) async {
    let message = NtfyMessage(
      id: id, topic: topic, time: clock.now(), title: title ?? "T\(id)", body: "body",
      priority: Priority(clamping: priority))
    _ = try? await history.append(message)
  }

  /// A message that arrived and was shown now.
  func arrive(
    _ id: String, topic: String = "ci", priority: Int = 3, title: String? = nil
  ) async {
    await queue(id, topic: topic, priority: priority, title: title)
    await history.markNotified(topic: topic, id: id, at: clock.now())
  }

  /// The message count each posted digest states in its first line.
  var counts: [Int] {
    get async {
      await poster.digests.compactMap { digest in
        digest.body.firstMatch(of: /([0-9]+) messages? since/).flatMap { Int($0.1) }
      }
    }
  }

  func minutes(_ count: Double) { clock.advance(by: .seconds(count * 60)) }

  /// An absence of `away` minutes, during which `messages` arrive, the first of them urgent.
  func absence(
    away: Double = 70, messages: Int = 3, priority: Int = 4,
    leaving: SystemEvent = .screenLocked, returning: SystemEvent = .screenUnlocked
  ) async {
    minutes(1)
    await runner.process(leaving)
    minutes(away)
    let start = await poster.digests.count
    for index in 0..<messages {
      let urgent = index == 0 && priority >= 4
      await arrive(
        "m\(start)-\(index)-\(clock.now())", priority: urgent ? priority : 3,
        title: urgent ? "Urgent" : "Other")
    }
    // Nothing arrives in the very instant of the digest.
    minutes(1)
    await runner.process(returning)
  }
}

@Suite struct AwayDigestRunnerTests {
  /// One message has no rest to write a line about: a set endpoint changes nothing.
  @Test(arguments: [nil, "https://gw.example.com/anthropic"])
  func returningAfterALongAbsencePostsTheFacts(endpoint: String?) async {
    let rig = DigestRig(summary: SummarySettings(enabled: true, endpoint: endpoint))
    await rig.absence(messages: 1, priority: 5)
    #expect(await rig.poster.digests.map(\.title) == ["While you were away"])
    #expect(await rig.counts == [1])
    #expect(await rig.poster.digests.last?.messages.count == 1)
    #expect(await rig.record.lastDigest == rig.clock.now())
    #expect(await rig.runner.takeCalm() == nil)
  }

  @Test func ordinaryMessagesMakeACalmReturnSaidOnce() async {
    let rig = DigestRig()
    rig.minutes(1)
    let locked = rig.clock.now()
    await rig.runner.process(.screenLocked)
    rig.minutes(70)
    for index in 0..<30 { await rig.arrive("m\(index)") }
    await rig.runner.process(.screenUnlocked)
    #expect(await rig.poster.digests.isEmpty)
    #expect(await rig.runner.takeCalm() == CalmReturn(count: 30, since: locked))
    #expect(await rig.runner.takeCalm() == nil)
    #expect(await rig.record.lastDigest == rig.clock.now())
  }

  @Test func theSameOpenMessagePostsNoSecondDigest() async {
    let rig = DigestRig()
    await rig.absence(messages: 1, priority: 5)
    await rig.absence(messages: 2, priority: 3)
    #expect(await rig.poster.digests.count == 1)
    #expect(await rig.runner.takeCalm()?.count == 2)
  }

  @Test func theWindowStartsAtTheLaterOfTheLastDigestAndLook() async {
    let rig = DigestRig()
    rig.minutes(1)
    await rig.arrive("before", priority: 5)
    rig.minutes(1)
    await rig.record.looked(at: rig.clock.now())
    await rig.absence(messages: 2, priority: 3)
    #expect(await rig.poster.digests.isEmpty)
  }

  @Test func aDownFromBeforeTheWindowWithItsUpInItIsRecovered() async {
    let rig = DigestRig()
    await rig.arrive("down", priority: 4, title: "Web Down [Uptime-Kuma]")
    rig.minutes(2 * 24 * 60)
    await rig.record.looked(at: rig.clock.now())
    await rig.runner.process(.screenLocked)
    rig.minutes(70)
    await rig.arrive("up", title: "Web Up [Uptime-Kuma]")
    await rig.arrive("urgent", priority: 5)
    await rig.runner.process(.screenUnlocked)
    #expect(await rig.poster.digests.last?.body.contains("Recovered: Web, down 2 d") == true)
  }

  @Test func aNewRunnerOnTheSameHealthFileCoversTheOldWindow() async {
    let url = FileManager.default.temporaryDirectory
      .appending(path: "digest-\(UUID().uuidString)", directoryHint: .isDirectory)
      .appending(path: "health.json")
    let rig = DigestRig()
    func runner() async -> (AwayDigestRunner, HealthRecorder) {
      let health = HealthRecorder(
        store: FileHealthStore(url: url), usage: ProcessUsageReader(), clock: rig.clock)
      await health.start(app: "1.0.0")
      let runner = AwayDigestRunner(
        events: rig.events, config: rig.config, inbox: rig.history, poster: rig.poster,
        record: health, status: nil, clock: rig.clock,
        summarizers: SummarizerProvider(
          keys: InMemorySecretStore(), make: { _, _, _, _, _ in nil }, device: { nil }))
      return (runner, health)
    }
    let (first, health) = await runner()
    await health.look(panel: true)
    let looked = rig.clock.now()
    rig.minutes(5)
    await rig.arrive("urgent", priority: 5)
    await health.end(.quit)
    await first.stop()

    let (second, _) = await runner()
    await second.process(.screenLocked)
    rig.minutes(70)
    await second.process(.screenUnlocked)
    #expect(await rig.poster.digests.count == 1)
    #expect(rig.clock.now() > looked)
  }

  @Test func theBatchIsClaimedOnlyWhileTheDigestSpeaksForIt() async {
    let rig = DigestRig()
    #expect(await !rig.runner.claims())
    await rig.runner.process(.screenLocked)
    rig.minutes(30)
    #expect(await !rig.runner.claims())
    rig.minutes(40)
    #expect(await rig.runner.claims())
    await rig.config.update { $0.pausedUntil = rig.clock.now().addingTimeInterval(3600) }
    #expect(await !rig.runner.claims())
    await rig.config.update {
      $0.pausedUntil = nil
      $0.summary.enabled = false
    }
    #expect(await !rig.runner.claims())
  }

  @Test(arguments: [SystemEvent.screenUnlocked, .screensDidWake])
  func unlockCountsAfterALockAndAWakeDoesNot(event: SystemEvent) async {
    let rig = DigestRig()
    await rig.absence(returning: event)
    #expect(await rig.poster.digests.count == (event == .screenUnlocked ? 1 : 0))
  }

  @Test func aShortAbsenceSaysNothing() async {
    let rig = DigestRig()
    await rig.absence(away: 50)
    #expect(await rig.poster.digests.isEmpty)
    #expect(await rig.runner.takeCalm() == nil)
  }

  @Test func theNextDigestStartsWhereTheLastOneStopped() async {
    let rig = DigestRig()
    await rig.absence()
    await rig.absence(messages: 4)
    #expect(await rig.counts == [3, 4])
  }

  @Test func aDisabledDigestPostsNothing() async {
    let rig = DigestRig(summary: SummarySettings(enabled: false, endpoint: "https://x.example.com"))
    await rig.absence(away: 90)
    #expect(await rig.poster.digests.isEmpty)
  }

  @Test func openingTheWindowNeverPosts() async {
    let rig = DigestRig()
    rig.minutes(90)
    await rig.arrive("urgent", priority: 5)
    await rig.runner.windowOpened()
    #expect(await rig.poster.digests.isEmpty)
  }

  @Test func aPosterThatFailsKeepsTheWindowForTheNextOne() async {
    let rig = DigestRig()
    await rig.poster.failNext(1)
    await rig.absence()
    #expect(await rig.poster.digests.isEmpty)
    #expect(await rig.record.lastDigest == nil)
    await rig.absence(messages: 1)
    #expect(await rig.counts == [4])
  }

  @Test func aPauseHoldsTheDigestAndTheMessagesRollOver() async {
    let rig = DigestRig()
    await rig.config.update { $0.pausedUntil = rig.clock.now().addingTimeInterval(24 * 3600) }
    await rig.absence()
    #expect(await rig.poster.digests.isEmpty)
    #expect(await rig.record.lastDigest == nil)
    await rig.config.update { $0.pausedUntil = nil }
    await rig.absence(messages: 1)
    #expect(await rig.counts == [4])
  }

  @Test func quietHoursHoldTheDigest() async throws {
    let rig = DigestRig()
    let start = try #require(ClockTime(hour: 0, minute: 0))
    let end = try #require(ClockTime(hour: 23, minute: 59))
    await rig.config.update { $0.quietHours = QuietHours(enabled: true, start: start, end: end) }
    await rig.absence()
    #expect(await rig.poster.digests.isEmpty)
  }

  @Test func aMeetingHoldsTheDigest() async {
    let rig = DigestRig()
    await rig.config.update { $0.meeting.mode = .pause }
    rig.meeting.set(.active(.presenting))
    await rig.absence()
    #expect(await rig.poster.digests.isEmpty)
  }

  @Test func theEventStreamDrivesTheRunner() async {
    let rig = DigestRig()
    await rig.runner.start()
    let reads = rig.clock.nowReads
    rig.events.send(.screenLocked)
    // The runner stamps the lock with the clock once it takes the event; the absence starts then.
    #expect(await eventually { rig.clock.nowReads > reads })
    rig.minutes(70)
    await rig.arrive("urgent", priority: 5)
    rig.events.send(.screenUnlocked)
    let posted = await eventually { await rig.poster.digests.count == 1 }
    await rig.runner.stop()
    #expect(posted)
  }

  @Test @MainActor func thePanelSaysACalmReturnUntilItWasOpenedOnce() async {
    let rig = DigestRig()
    let fixture = PipelineFixture()
    let source = ManualPipelineSource()
    source.set(
      PipelineHandles(
        store: rig.history, delivery: fixture.delivery, supervisor: nil,
        attachments: fixture.attachments, digest: rig.runner))
    let model = AppModel(
      source: source, meeting: rig.meeting, config: rig.config,
      permissions: InMemoryNotificationPermission(.allowed), clock: rig.clock,
      configChanges: { AsyncStream { _ in } })
    await rig.absence(messages: 1, priority: 3)
    await model.menuOpened()
    #expect(model.awayLine?.hasPrefix("While away: 1 message since ") == true)
    #expect(model.awayLine?.hasSuffix(", nothing new needs you") == true)
    await model.menuOpened()
    #expect(model.awayLine == nil)
  }
}
