import Foundation
import NtfyCore
import NtfyPlatform

/// The last seven local days of the health record, summed.
struct HealthWeek: Encodable, Equatable {
  static let dayCount = 7

  var connectedMinutes: Double = 0
  var drops = HealthDrops()
  var received = 0
  var lateAwake = 0
  var longestDelaySeconds = 0
  var cpuSeconds: Double = 0
  var footprintMaxBytes: UInt64 = 0
  var openings = 0

  init(_ record: HealthRecord, now: Date) {
    let calendar = Calendar(identifier: .gregorian)
    let today = calendar.startOfDay(for: now)
    let first = calendar.date(byAdding: .day, value: 1 - Self.dayCount, to: today) ?? today
    let parts = calendar.dateComponents([.year, .month, .day], from: first)
    let oldest = String(
      format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    for day in record.days where day.day >= oldest {
      connectedMinutes += day.connectedMinutes
      drops.sleep += day.drops.sleep
      drops.network += day.drops.network
      drops.server += day.drops.server
      received += day.received
      lateAwake += day.lateAwake
      longestDelaySeconds = max(longestDelaySeconds, day.longestDelaySeconds)
      cpuSeconds += day.cpuSeconds
      footprintMaxBytes = max(footprintMaxBytes, day.footprintMaxBytes)
      openings += day.openings
    }
  }
}

/// The newest run as `status --json` prints it; every key is present.
struct HealthLastRun: Encodable {
  let run: HealthRun

  private enum CodingKeys: String, CodingKey {
    case start, lastAlive, end, how, app, connectedAfterMs
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(run.start, forKey: .start)
    try container.encode(run.lastAlive, forKey: .lastAlive)
    try container.encode(run.end, forKey: .end)
    try container.encode(run.how, forKey: .how)
    try container.encode(run.app, forKey: .app)
    try container.encode(run.connectedAfterMs, forKey: .connectedAfterMs)
  }
}

/// What the CLI finds in the health record, which only the app writes.
enum HealthReadout {
  case found(HealthRecord)
  case none
  case unreadable(NtfyError)

  init(file: URL) {
    do throws(NtfyError) {
      self = try FileHealthStore(url: file).peek().map(Self.found) ?? .none
    } catch {
      self = .unreadable(error)
    }
  }
}

/// `health` in `status --json`.
struct HealthStatus: Encodable {
  /// `ok`, `none` or `unreadable`.
  let state: String
  let lastRun: HealthLastRun?
  let week: HealthWeek?

  private enum CodingKeys: String, CodingKey { case state, lastRun, week }

  init(_ readout: HealthReadout, now: Date) {
    switch readout {
    case .found(let record):
      state = "ok"
      lastRun = record.runs.last.map(HealthLastRun.init)
      week = HealthWeek(record, now: now)
    case .none:
      (state, lastRun, week) = ("none", nil, nil)
    case .unreadable:
      (state, lastRun, week) = ("unreadable", nil, nil)
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(state, forKey: .state)
    try container.encode(lastRun, forKey: .lastRun)
    try container.encode(week, forKey: .week)
  }
}
