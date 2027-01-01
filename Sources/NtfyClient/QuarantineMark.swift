import CoreServices
import Foundation
import NtfyCore
import os

/// Marks a file as downloaded from the web by this app, as a browser does.
///
/// The system's quarantine calls wait on a service that may never answer, so they run on their own
/// queue with a time limit, never on Swift's cooperative pool. Where the write does not answer, the
/// mark is put on the file directly; the quarantine database then has no record of the origin.
struct QuarantineMark: Sendable {
  private static let attempts = 5
  private static let log = Logger(subsystem: "com.jkrumm.ntfy-mac", category: "attachments")

  private let limit: Duration
  private let write: @Sendable (URL) throws -> Void
  private let recorded: @Sendable (URL) -> Bool
  /// Serial, so a service that never answers holds one thread, not one per file.
  private let queue = DispatchQueue(label: "com.jkrumm.ntfy-mac.quarantine")

  /// - Parameters:
  ///   - limit: how long one system call may take.
  ///   - write: the system's quarantine write; only tests replace it.
  ///   - recorded: whether the database knows the file's origin; only tests replace it.
  init(
    limit: Duration = .seconds(2),
    write: @escaping @Sendable (URL) throws -> Void = QuarantineMark.systemWrite,
    recorded: @escaping @Sendable (URL) -> Bool = QuarantineMark.systemRecorded
  ) {
    self.limit = limit
    self.write = write
    self.recorded = recorded
  }

  /// Throws when the file could not be marked.
  ///
  /// macOS keeps the type and agent name in the user's quarantine database, and under parallel
  /// writes drops them now and then without an error, so they are read back and written again. The
  /// mark on the file stays either way; where the database is out of reach this still succeeds.
  func apply(to file: URL) async throws {
    let (write, recorded) = (write, recorded)
    for _ in 1...Self.attempts {
      let wrote = await boundedCall(limit, on: queue) { Result { try write(file) } }
      guard let wrote else {
        Self.log.notice("the system did not answer; marking an attachment directly")
        try Self.setAttribute(on: file)
        return
      }
      try wrote.get()
      guard let found = await boundedCall(limit, on: queue, { recorded(file) }) else { break }
      if found { return }
    }
    Self.log.notice("the quarantine database did not record where an attachment came from")
  }

  static func systemWrite(_ file: URL) throws {
    var values = URLResourceValues()
    values.quarantineProperties = [
      kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
      kLSQuarantineAgentNameKey as String: "ntfy-mac",
    ]
    var marked = file
    try marked.setResourceValues(values)
  }

  /// A fresh URL, since a URL caches what it read. Unreadable counts as not recorded.
  static func systemRecorded(_ file: URL) -> Bool {
    let values = try? URL(fileURLWithPath: file.path)
      .resourceValues(forKeys: [.quarantinePropertiesKey])
    return values?.quarantineProperties?[kLSQuarantineTypeKey as String] != nil
  }

  /// The extended attribute itself: flags, time, agent. A plain system call, no service.
  private static func setAttribute(on file: URL) throws {
    let value = Data("0081;\(String(Int(Date().timeIntervalSince1970), radix: 16));ntfy-mac;".utf8)
    let status = value.withUnsafeBytes {
      setxattr(file.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0)
    }
    guard status == 0 else { throw NtfyError.storage("cannot mark the attachment as downloaded") }
  }
}
