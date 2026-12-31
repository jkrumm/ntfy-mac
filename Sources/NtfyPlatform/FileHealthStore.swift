import Darwin
import Foundation
import NtfyCore

/// The health record as `health.json` beside the history database, mode 600.
public struct FileHealthStore: HealthStoring {
  private let url: URL

  public init(url: URL) {
    self.url = url
  }

  /// `<application support>/ntfy-mac/health.json`.
  public static func defaultURL(applicationSupport: URL) -> URL {
    applicationSupport
      .appending(path: "ntfy-mac", directoryHint: .isDirectory)
      .appending(path: "health.json", directoryHint: .notDirectory)
  }

  /// A file that does not decode is renamed to `health.json.broken` and counts as none. One a
  /// newer version wrote is an error, so it is never overwritten.
  public func load() throws(NtfyError) -> HealthRecord? {
    guard let data = try AtomicFile.read(url) else { return nil }
    if let record = try decode(data) { return record }
    let broken = url.appendingPathExtension("broken")
    guard rename(url.path, broken.path) == 0 else {
      throw .storage("cannot set aside \(url.lastPathComponent): errno \(errno)")
    }
    return nil
  }

  /// `load` for a reader that does not own the file: it never renames, and a file that does not
  /// decode is an error.
  public func peek() throws(NtfyError) -> HealthRecord? {
    guard let data = try AtomicFile.read(url) else { return nil }
    guard let record = try decode(data) else {
      throw .storage("\(url.lastPathComponent) does not decode")
    }
    return record
  }

  /// Nil for a file that does not decode.
  private func decode(_ data: Data) throws(NtfyError) -> HealthRecord? {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    if let header = try? decoder.decode(Header.self, from: data),
      header.version > HealthRecord.currentVersion
    {
      throw .storage("\(url.lastPathComponent) was written by a newer version")
    }
    return try? decoder.decode(HealthRecord.self, from: data)
  }

  public func save(_ record: HealthRecord) throws(NtfyError) {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    let data: Data
    do {
      data = try encoder.encode(record)
    } catch {
      throw .storage("cannot encode the health record: \(error.localizedDescription)")
    }
    try AtomicFile.write(data, to: url)
  }

  private struct Header: Decodable {
    let version: Int
  }
}

/// CPU time and peak footprint of this process, from `proc_pid_rusage`.
public struct ProcessUsageReader: ProcessUsageReading {
  public init() {}

  public func usage() -> ProcessUsage? {
    var info = rusage_info_v4()
    let status = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
      }
    }
    var timebase = mach_timebase_info_data_t()
    guard status == 0, mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else {
      return nil
    }
    // The CPU times are in Mach time units, not nanoseconds.
    let ticks = Double(info.ri_user_time + info.ri_system_time)
    let nanoseconds = ticks * Double(timebase.numer) / Double(timebase.denom)
    return ProcessUsage(
      cpuSeconds: nanoseconds / 1e9, footprintMaxBytes: info.ri_lifetime_max_phys_footprint)
  }
}
