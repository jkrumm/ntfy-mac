import Foundation
import NtfyCore
import NtfyPlatform
import NtfyTesting
import Synchronization
import Testing

private final class ScriptedUsage: ProcessUsageReading {
  private let value = Mutex(ProcessUsage(cpuSeconds: 0, footprintMaxBytes: 0))

  func set(cpu: Double, footprint: UInt64) {
    value.withLock { $0 = ProcessUsage(cpuSeconds: cpu, footprintMaxBytes: footprint) }
  }

  func usage() -> ProcessUsage? { value.withLock { $0 } }
}

private struct Rig {
  let directory = FileManager.default.temporaryDirectory
    .appending(path: "health-\(UUID().uuidString)", directoryHint: .isDirectory)
  /// 2023-11-14 22:13:20 UTC.
  let clock = FakeClock()
  let usage = ScriptedUsage()

  var url: URL { directory.appending(path: "health.json") }

  func recorder() throws -> HealthRecorder {
    HealthRecorder(
      store: FileHealthStore(url: url), usage: usage, clock: clock,
      timeZone: try #require(TimeZone(identifier: "UTC")))
  }

  func record() throws -> HealthRecord {
    try #require(try FileHealthStore(url: url).load())
  }

  func message(at time: Date) -> NtfyMessage {
    NtfyMessage(
      id: "marked-id", topic: "marked-topic", time: time, title: "marked-title",
      body: "marked-body")
  }
}

@Suite struct HealthRecorderTests {
  @Test func aRunWithoutAnEndReadsUnknown() async throws {
    let rig = Rig()
    await (try rig.recorder()).start(app: "1.0.0")
    rig.clock.advance(by: .seconds(60))
    let second = try rig.recorder()
    await second.start(app: "1.0.1")
    rig.clock.advance(by: .seconds(60))
    await second.end(.update)

    let runs = try rig.record().runs
    #expect(runs.map(\.how) == [.unknown, .update])
    #expect(runs[0].end == nil)
    #expect(runs[1].end == rig.clock.now())
    #expect(runs[1].app == "1.0.1")
  }

  @Test func theTimeWithoutATopicIsNoGap() async throws {
    let rig = Rig()
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    await recorder.connection(.connected)
    await recorder.connection(.noTopics(until: rig.clock.now()))
    rig.clock.advance(by: .seconds(2 * 3600))
    await recorder.connection(.connecting)
    #expect(await recorder.connection(.connected) == nil)
  }

  @Test func aMessageStampedDuringSleepIsNotLate() async throws {
    let rig = Rig()
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    rig.clock.advance(by: .seconds(2))
    await recorder.connection(.connected)
    await recorder.connection(.paused)
    rig.clock.advance(by: .seconds(600))
    let duringSleep = rig.clock.now()
    rig.clock.advance(by: .seconds(600))
    await recorder.connection(.connecting)
    await recorder.connection(.connected)
    await recorder.received([rig.message(at: duringSleep)])
    rig.clock.advance(by: .seconds(100))
    await recorder.received([rig.message(at: rig.clock.now().addingTimeInterval(-30))])
    await recorder.received([rig.message(at: rig.clock.now().addingTimeInterval(-5))])
    await recorder.tick()

    let record = try rig.record()
    let day = try #require(record.days.last)
    #expect(day.received == 3)
    #expect(day.lateAwake == 1)
    #expect(day.longestDelaySeconds == 30)
    #expect(record.runs.first?.connectedAfterMs == 2000)
  }

  @Test func dropsAreCountedByWhereTheConnectionWent() async throws {
    let rig = Rig()
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    for next in [
      ConnectionStatus.paused, .offline, .backingOff(until: rig.clock.now(), attempt: 1),
      .stopped,
    ] {
      await recorder.connection(.connected)
      rig.clock.advance(by: .seconds(60))
      await recorder.connection(next)
    }

    let day = try #require(try rig.record().days.last)
    #expect(day.drops.sleep == 1)
    #expect(day.drops.network == 1)
    #expect(day.drops.server == 1)
    #expect(day.connectedMinutes == 4)
  }

  @Test func connectedTimeIsSplitAtMidnight() async throws {
    let rig = Rig()
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    await recorder.connection(.connected)
    rig.clock.advance(by: .seconds(2 * 60 * 60))
    await recorder.tick()

    let days = try rig.record().days
    #expect(days.map(\.day) == ["2023-11-14", "2023-11-15"])
    #expect(abs(days.map(\.connectedMinutes).reduce(0, +) - 120) < 0.001)
    #expect(abs(days[0].connectedMinutes - 106.0 - 40.0 / 60) < 0.001)
  }

  @Test func costAndOpeningsAreCounted() async throws {
    let rig = Rig()
    let recorder = try rig.recorder()
    rig.usage.set(cpu: 1.5, footprint: 100)
    await recorder.start(app: "1.0.0")
    rig.usage.set(cpu: 2, footprint: 90)
    await recorder.look(panel: true)
    rig.clock.advance(by: .seconds(5))
    await recorder.look(panel: false)

    let record = try rig.record()
    let day = try #require(record.days.last)
    #expect(day.cpuSeconds == 2)
    #expect(day.footprintMaxBytes == 100)
    #expect(day.openings == 1)
    #expect(record.lastLook == rig.clock.now())
  }

  @Test func onlyALookThatCouldSeeEverythingCountsForTheDigest() async throws {
    let rig = Rig()
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    // Without a stream there is nothing to miss.
    await recorder.look(panel: true)
    let first = rig.clock.now()
    #expect(await recorder.lastSeen() == first)
    await recorder.connection(.offline)
    rig.clock.advance(by: .seconds(60))
    await recorder.look(panel: true)
    #expect(await recorder.lastSeen() == first)
    #expect(await recorder.lastLook() == rig.clock.now())
    await recorder.connection(.connected)
    await recorder.look(panel: false)
    #expect(await recorder.lastSeen() == rig.clock.now())
    rig.clock.advance(by: .seconds(60))
    await recorder.digestSettled(at: rig.clock.now())
    #expect(try rig.record().lastDigest == rig.clock.now())
    #expect(await recorder.lastSeen() == rig.clock.now())
  }

  @Test func dayNinetyOneDropsDayOne() async throws {
    let rig = Rig()
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    await recorder.end(.quit)
    let later = try rig.recorder()
    for _ in 1..<90 { rig.clock.advance(by: .seconds(24 * 60 * 60)) }
    await later.start(app: "1.0.0")
    #expect(try rig.record().days.first?.day == "2023-11-14")
    #expect(try rig.record().runs.count == 2)

    rig.clock.advance(by: .seconds(24 * 60 * 60))
    await later.tick()
    #expect(try rig.record().days.map(\.day) == ["2024-02-11", "2024-02-12"])
    #expect(try rig.record().runs.count == 1)
  }

  @Test func nothingOfAMessageReachesTheFile() async throws {
    let rig = Rig()
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    rig.clock.advance(by: .seconds(60))
    await recorder.received([rig.message(at: rig.clock.now().addingTimeInterval(-20))])
    await recorder.end(.quit)

    let text = try String(contentsOf: rig.url, encoding: .utf8)
    #expect(text.contains("\"received\":1"))
    #expect(!text.contains("marked"))
    let mode = try FileManager.default.attributesOfItem(atPath: rig.url.path)[.posixPermissions]
    #expect(mode as? Int == 0o600)
  }

  @Test func aBrokenFileIsSetAsideAndStartedFresh() async throws {
    let rig = Rig()
    try FileManager.default.createDirectory(at: rig.directory, withIntermediateDirectories: true)
    try Data("{ not json".utf8).write(to: rig.url)
    await (try rig.recorder()).start(app: "1.0.0")

    let broken = rig.url.appendingPathExtension("broken")
    #expect(try String(contentsOf: broken, encoding: .utf8) == "{ not json")
    #expect(try rig.record().runs.count == 1)
  }

  @Test func aNewerFileIsNeverWritten() async throws {
    let rig = Rig()
    try FileManager.default.createDirectory(at: rig.directory, withIntermediateDirectories: true)
    let newer = #"{"version":2,"other":true}"#
    try Data(newer.utf8).write(to: rig.url)
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    await recorder.end(.quit)

    #expect(try String(contentsOf: rig.url, encoding: .utf8) == newer)
  }

  @Test func anUnreadableFileIsNeverWritten() async throws {
    let rig = Rig()
    // A directory in the file's place cannot be read.
    try FileManager.default.createDirectory(at: rig.url, withIntermediateDirectories: true)
    let recorder = try rig.recorder()
    await recorder.start(app: "1.0.0")
    await recorder.end(.quit)

    #expect(try FileManager.default.contentsOfDirectory(atPath: rig.url.path).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: rig.directory.path).count == 1)
  }

  @Test func theProcessReportsItsOwnCost() throws {
    let usage = try #require(ProcessUsageReader().usage())
    var spent = rusage()
    getrusage(RUSAGE_SELF, &spent)
    let seconds = [spent.ru_utime, spent.ru_stime]
      .map { Double($0.tv_sec) + Double($0.tv_usec) / 1e6 }.reduce(0, +)
    #expect(usage.cpuSeconds > seconds / 4)
    #expect(usage.cpuSeconds < seconds * 4 + 1)
    #expect(usage.footprintMaxBytes > 1_000_000)
  }
}
