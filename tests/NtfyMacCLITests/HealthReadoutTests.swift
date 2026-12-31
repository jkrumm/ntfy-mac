import Foundation
import NtfyPlatform
import Testing

@testable import NtfyCore
@testable import NtfyMacCLI

/// Writes `record` where the app keeps it in the rig's data directory.
private func store(_ record: HealthRecord, in rig: CLIRig) throws {
  let url = FileHealthStore.defaultURL(applicationSupport: rig.paths.applicationSupport)
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try FileHealthStore(url: url).save(record)
}

private func run(
  from start: Date, to end: Date, _ how: HealthRun.End = .quit
) -> HealthRun {
  HealthRun(
    start: start, lastAlive: end, end: how == .unknown ? nil : end, how: how, app: "2.4.1")
}

private func today(_ now: Date, _ change: (inout HealthDay) -> Void) -> HealthDay {
  let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
  var day = HealthDay(
    day: String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
  change(&day)
  return day
}

private let hour: TimeInterval = 3600

extension DoctorCommandTests {
  private func check(_ name: String, _ result: RunResult) throws -> [String: Any] {
    let list = try #require(try result.json()["checks"] as? [[String: Any]])
    return try #require(list.first { $0["name"] as? String == name })
  }

  /// A record with one run that ended and one that began `gap` seconds later, an hour ago.
  private func record(_ rig: CLIRig, gap: TimeInterval, _ how: HealthRun.End) -> HealthRecord {
    let restart = rig.clock.now().addingTimeInterval(-hour)
    let stopped = restart.addingTimeInterval(-gap)
    var record = HealthRecord()
    record.runs = [
      run(from: stopped.addingTimeInterval(-hour), to: stopped, how),
      HealthRun(start: restart, lastAlive: rig.clock.now(), app: "2.4.1"),
    ]
    return record
  }

  @Test func aStoredGapWarnsOnUptimeAndNamesBothTimes() async throws {
    let rig = CLIRig()
    let stored = record(rig, gap: 83 * hour, .quit)
    try store(stored, in: rig)
    let result = await rig.run("doctor", "--json")
    #expect(result.exit == .success)
    let uptime = try check("uptime", result)
    #expect(uptime["status"] as? String == "warn")
    let message = try #require(uptime["message"] as? String)
    #expect(message.contains("83 h"))
    #expect(message.contains(MessageText.timestamp(try #require(stored.runs[0].end))))
    #expect(message.contains(MessageText.timestamp(stored.runs[1].start)))
  }

  @Test(arguments: [
    (HealthRun.End.unknown, 60.0, "ok"), (.unknown, 71.0, "warn"),
    (.quit, 9.0, "ok"), (.quit, 11.0, "warn"),
  ])
  func theGapThatWarnsDependsOnHowTheRunEnded(
    how: HealthRun.End, minutes: Double, status: String
  ) async throws {
    let rig = CLIRig()
    try store(record(rig, gap: minutes * 60, how), in: rig)
    let uptime = try check("uptime", await rig.run("doctor", "--json"))
    #expect(uptime["status"] as? String == status)
  }

  @Test func aGapThatEndedOverAWeekAgoIsForgotten() async throws {
    let rig = CLIRig()
    let now = rig.clock.now()
    var record = HealthRecord()
    record.runs = [
      run(from: now - 400 * hour, to: now - 300 * hour),
      HealthRun(start: now - 200 * hour, lastAlive: now, app: "2.4.1"),
    ]
    try store(record, in: rig)
    let uptime = try check("uptime", await rig.run("doctor", "--json"))
    #expect(uptime["status"] as? String == "ok")
  }

  @Test func anAppThatIsStillOffWarnsOnUptime() async throws {
    let rig = CLIRig(app: FakeApp(failure: .appUnavailable))
    let now = rig.clock.now()
    var record = HealthRecord()
    record.runs = [run(from: now - 5 * hour, to: now - 2 * hour)]
    try store(record, in: rig)
    let uptime = try check("uptime", await rig.run("doctor", "--json"))
    #expect(uptime["status"] as? String == "warn")
    let message = try #require(uptime["message"] as? String)
    #expect(message.contains(MessageText.timestamp(now - 2 * hour)))
    #expect(message.contains(MessageText.timestamp(now)))
  }

  @Test(arguments: [(1, "ok"), (2, "warn")])
  func lateMessagesWarnOnDelayAboveOnePercent(late: Int, status: String) async throws {
    let rig = CLIRig()
    var record = HealthRecord()
    record.days = [
      today(rig.clock.now()) {
        $0.received = 100
        $0.lateAwake = late
      }
    ]
    try store(record, in: rig)
    let result = await rig.run("doctor", "--json")
    #expect(result.exit == .success)
    #expect(try check("delay", result)["status"] as? String == status)
  }

  @Test(arguments: [
    (150, 10.0, "ok"), (250, 10.0, "warn"), (150, 40.0, "warn"),
  ])
  func memoryAndProcessorTimeWarnOnCost(
    megabytes: Int, cpuSeconds: Double, status: String
  ) async throws {
    let rig = CLIRig()
    var record = HealthRecord()
    record.days = [
      today(rig.clock.now()) {
        $0.footprintMaxBytes = UInt64(megabytes) * 1_000_000
        $0.cpuSeconds = cpuSeconds
        $0.connectedMinutes = 120
      }
    ]
    try store(record, in: rig)
    let result = await rig.run("doctor", "--json")
    #expect(result.exit == .success)
    #expect(try check("cost", result)["status"] as? String == status)
  }

  @Test func withoutARecordTheHealthChecksAreSkipped() async throws {
    let result = await CLIRig().run("doctor", "--json")
    for name in ["uptime", "delay", "cost"] {
      #expect(try check(name, result)["status"] as? String == "skipped", "\(name)")
    }
  }

  @Test func aBrokenRecordWarnsAndIsLeftAlone() async throws {
    let rig = CLIRig()
    let url = FileHealthStore.defaultURL(applicationSupport: rig.paths.applicationSupport)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("{".utf8).write(to: url)
    let result = await rig.run("doctor", "--json")
    #expect(result.exit == .success)
    for name in ["uptime", "delay", "cost"] {
      #expect(try check(name, result)["status"] as? String == "warn", "\(name)")
    }
    #expect(try Data(contentsOf: url) == Data("{".utf8))
  }
}

extension StatusAndLoginItemTests {
  private func health(_ rig: CLIRig) async throws -> [String: Any] {
    try #require(try await rig.run("status", "--json").json()["health"] as? [String: Any])
  }

  @Test func statusSaysThereIsNoHealthRecord() async throws {
    let health = try await health(CLIRig())
    #expect(health["state"] as? String == "none")
    #expect(health["lastRun"] is NSNull)
    #expect(health["week"] is NSNull)
  }

  @Test func statusReportsTheLastRunAndTheWeek() async throws {
    let rig = CLIRig()
    let now = rig.clock.now()
    var record = HealthRecord()
    record.runs = [HealthRun(start: now - hour, lastAlive: now, app: "2.4.1")]
    record.days = [
      today(now - 30 * 24 * hour) { $0.received = 500 },
      today(now) {
        $0.received = 100
        $0.lateAwake = 2
      },
    ]
    try store(record, in: rig)
    let health = try await health(rig)
    #expect(health["state"] as? String == "ok")
    let last = try #require(health["lastRun"] as? [String: Any])
    #expect(last["app"] as? String == "2.4.1")
    #expect(last["end"] is NSNull)
    #expect(last["how"] is NSNull)
    let week = try #require(health["week"] as? [String: Any])
    #expect(week["received"] as? Int == 100)
    #expect(week["lateAwake"] as? Int == 2)
  }

  @Test func statusSaysTheRecordIsUnreadable() async throws {
    let rig = CLIRig()
    try rig.scratch.write("{", to: "data/ntfy-mac/health.json")
    let health = try await health(rig)
    #expect(health["state"] as? String == "unreadable")
    #expect(health["week"] is NSNull)
  }
}
