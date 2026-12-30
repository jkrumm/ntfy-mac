import Foundation

/// What the app knows about its own life: when it ran, how late messages came and what it cost.
/// Numbers and times only. It never holds a topic, a title, a text, a server or a message id, and
/// nothing sends it anywhere.
public struct HealthRecord: Codable, Sendable, Equatable {
  public static let currentVersion = 1
  /// Days and runs older than this are dropped.
  public static let keptDays = 90

  public var version = HealthRecord.currentVersion
  public var runs: [HealthRun] = []
  /// When the user last looked: at the menu bar panel or the History window.
  public var lastLook: Date?
  /// When the last away digest was settled.
  public var lastDigest: Date?
  /// One entry per local day, oldest first.
  public var days: [HealthDay] = []

  public init() {}
}

/// One life of the app process.
public struct HealthRun: Codable, Sendable, Equatable {
  public enum End: String, Codable, Sendable {
    case quit
    /// Another process sent the quit Apple event: logout, restart, shutdown, Homebrew.
    case system
    case update
    /// The run left no end: a crash, a kill or a power loss.
    case unknown
  }

  public var start: Date
  /// The last time the record was written while this run was alive.
  public var lastAlive: Date
  public var end: Date?
  public var how: End?
  /// The app's version.
  public var app: String
  /// From the start to the first connection.
  public var connectedAfterMs: Int?
}

public struct HealthDrops: Codable, Sendable, Equatable {
  public var sleep = 0
  public var network = 0
  public var server = 0

  public init() {}
}

public struct HealthDay: Codable, Sendable, Equatable {
  /// `yyyy-MM-dd` in local time.
  public var day: String
  public var connectedMinutes: Double = 0
  public var drops = HealthDrops()
  /// Messages from the server stored for the first time.
  public var received = 0
  /// Of those, the ones stored more than 10 seconds late although the Mac was awake.
  public var lateAwake = 0
  public var longestDelaySeconds = 0
  public var cpuSeconds: Double = 0
  /// The process's peak memory footprint so far, as seen on this day.
  public var footprintMaxBytes: UInt64 = 0
  /// Times the menu bar panel was opened.
  public var openings = 0

  public init(day: String) {
    self.day = day
  }
}

/// Where the record is kept.
public protocol HealthStoring: Sendable {
  /// Nil when there is none yet. Throws when there is one that must not be overwritten: it cannot
  /// be read, or a newer version wrote it.
  func load() throws(NtfyError) -> HealthRecord?
  func save(_ record: HealthRecord) throws(NtfyError)
}

/// What the process has used since it started.
public struct ProcessUsage: Sendable, Equatable {
  public var cpuSeconds: Double
  public var footprintMaxBytes: UInt64

  public init(cpuSeconds: Double, footprintMaxBytes: UInt64) {
    self.cpuSeconds = cpuSeconds
    self.footprintMaxBytes = footprintMaxBytes
  }
}

public protocol ProcessUsageReading: Sendable {
  /// Nil when the system does not say.
  func usage() -> ProcessUsage?
}

/// Writes the health record of one run. It has no timer of its own: the record is saved at the
/// start and the end of the run, on a change of the connection, on a look and on `tick`.
public actor HealthRecorder {
  /// A message stored later than this after the server's time counts as late.
  public static let lateAfter: TimeInterval = 10

  private let store: any HealthStoring
  private let usageReader: any ProcessUsageReading
  private let clock: any Clock
  private let calendar: Calendar
  private let log: @Sendable (String) -> Void

  private var record = HealthRecord()
  /// False when the stored record must be left as it is.
  private var isWritable = true
  /// The current run's start; nil before `start` and after `end`.
  private var runStart: Date?
  private var status = ConnectionStatus.stopped
  private var connectedSince: Date?
  private var leftSleep: Date?
  private var countedCPU: Double = 0

  public init(
    store: any HealthStoring, usage: any ProcessUsageReading, clock: any Clock,
    timeZone: TimeZone = .current, log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    self.store = store
    self.usageReader = usage
    self.clock = clock
    self.calendar = calendar
    self.log = log
  }

  public func start(app: String) {
    guard runStart == nil else { return }
    do throws(NtfyError) {
      record = try store.load() ?? HealthRecord()
    } catch {
      isWritable = false
      log("health record left as it is: \(error)")
    }
    for index in record.runs.indices where record.runs[index].how == nil {
      record.runs[index].how = .unknown
    }
    let now = clock.now()
    runStart = now
    record.runs.append(HealthRun(start: now, lastAlive: now, app: app))
    write(at: now)
  }

  public func end(_ how: HealthRun.End) {
    guard runStart != nil else { return }
    let now = clock.now()
    record.runs[record.runs.count - 1].end = now
    record.runs[record.runs.count - 1].how = how
    write(at: now)
    runStart = nil
    connectedSince = nil
  }

  /// Takes a status of the stream. Leaving `connected` is a drop, except when the app stopped the
  /// stream itself.
  public func connection(_ new: ConnectionStatus) {
    guard let runStart, new != status else { return }
    let now = clock.now()
    countConnected(until: now)
    if status == .connected {
      connectedSince = nil
      switch new {
      case .paused: today(now) { $0.drops.sleep += 1 }
      case .offline: today(now) { $0.drops.network += 1 }
      case .stopped: break
      default: today(now) { $0.drops.server += 1 }
      }
    }
    if status == .paused { leftSleep = now }
    status = new
    if new == .connected {
      connectedSince = now
      let last = record.runs.count - 1
      if record.runs[last].connectedAfterMs == nil {
        record.runs[last].connectedAfterMs = Int(now.timeIntervalSince(runStart) * 1000)
      }
    }
    write(at: now)
  }

  /// Messages stored for the first time. Only one stamped while this run was up and the Mac awake
  /// says anything about delay.
  public func received(_ messages: [NtfyMessage]) {
    guard let runStart, !messages.isEmpty else { return }
    let now = clock.now()
    let awakeSince = max(runStart, leftSleep ?? runStart)
    let asleep = status == .paused
    today(now) { day in
      day.received += messages.count
      for message in messages where !asleep && message.time > awakeSince {
        let delay = max(now.timeIntervalSince(message.time), 0)
        day.longestDelaySeconds = max(day.longestDelaySeconds, Int(delay))
        if delay > Self.lateAfter { day.lateAwake += 1 }
      }
    }
  }

  /// Saves what was counted since the last write.
  public func tick() {
    guard runStart != nil else { return }
    write(at: clock.now())
  }

  /// The user looked at the menu bar panel (`panel`) or at the History window.
  public func look(panel: Bool) {
    guard runStart != nil else { return }
    let now = clock.now()
    record.lastLook = now
    if panel { today(now) { $0.openings += 1 } }
    write(at: now)
  }

  // MARK: Counting

  private func write(at now: Date) {
    countConnected(until: now)
    countUsage(at: now)
    record.runs[record.runs.count - 1].lastAlive = now
    prune(at: now)
    guard isWritable else { return }
    do throws(NtfyError) {
      try store.save(record)
    } catch {
      log("health record not saved: \(error)")
    }
  }

  /// Splits the connected time at local midnight.
  private func countConnected(until now: Date) {
    guard var from = connectedSince else { return }
    while from < now {
      let midnight = calendar.dateInterval(of: .day, for: from)?.end ?? now
      let until = min(midnight, now)
      today(from) { $0.connectedMinutes += until.timeIntervalSince(from) / 60 }
      from = until
    }
    connectedSince = now
  }

  private func countUsage(at now: Date) {
    guard let usage = usageReader.usage() else {
      log("health record: the process cost could not be read")
      return
    }
    let spent = max(usage.cpuSeconds - countedCPU, 0)
    countedCPU = usage.cpuSeconds
    today(now) { day in
      day.cpuSeconds += spent
      day.footprintMaxBytes = max(day.footprintMaxBytes, usage.footprintMaxBytes)
    }
  }

  private func today(_ date: Date, _ change: (inout HealthDay) -> Void) {
    let key = dayKey(date)
    if let index = record.days.lastIndex(where: { $0.day == key }) {
      change(&record.days[index])
      return
    }
    var day = HealthDay(day: key)
    change(&day)
    let index = record.days.firstIndex { $0.day > key } ?? record.days.endIndex
    record.days.insert(day, at: index)
  }

  private func prune(at now: Date) {
    let today = calendar.startOfDay(for: now)
    guard
      let oldest = calendar.date(byAdding: .day, value: 1 - HealthRecord.keptDays, to: today)
    else { return }
    let key = dayKey(oldest)
    record.days.removeAll { $0.day < key }
    record.runs.removeAll { $0.lastAlive < oldest }
  }

  private func dayKey(_ date: Date) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}
