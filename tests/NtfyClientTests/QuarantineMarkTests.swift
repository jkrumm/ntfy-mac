import Foundation
import Synchronization
import Testing

@testable import NtfyClient

@Suite struct QuarantineMarkTests {
  private func file() throws -> URL {
    let file = FileManager.default.temporaryDirectory
      .appendingPathComponent("ntfy-mac-quarantine-\(UUID().uuidString)")
    try Data("x".utf8).write(to: file)
    return file
  }

  private func attribute(_ file: URL) -> String {
    var buffer = [UInt8](repeating: 0, count: 256)
    let length = getxattr(file.path, "com.apple.quarantine", &buffer, buffer.count, 0, 0)
    return String(bytes: buffer.prefix(max(length, 0)), encoding: .utf8) ?? ""
  }

  /// Blocks its caller until the test ends, as a system service that does not answer.
  private final class Silence: Sendable {
    private let gate = DispatchSemaphore(value: 0)
    func wait() { gate.wait() }
    func end() { gate.signal() }
  }

  @Test func aWriteThatNeverAnswersStillMarksTheFile() async throws {
    let silence = Silence()
    defer { silence.end() }
    let target = try file()
    defer { try? FileManager.default.removeItem(at: target) }
    let mark = QuarantineMark(limit: .milliseconds(50), write: { _ in silence.wait() })
    try await mark.apply(to: target)
    #expect(attribute(target).hasPrefix("0081;"))
    #expect(attribute(target).contains(";ntfy-mac;"))
  }

  @Test func aReadBackThatNeverAnswersIsNotRepeated() async throws {
    let silence = Silence()
    defer { silence.end() }
    let writes = Mutex(0)
    let mark = QuarantineMark(
      limit: .milliseconds(50), write: { _ in writes.withLock { $0 += 1 } },
      recorded: { _ in
        silence.wait()
        return true
      })
    try await mark.apply(to: try file())
    #expect(writes.withLock { $0 } == 1)
  }

  @Test func aRecordTheDatabaseDroppedIsWrittenAgain() async throws {
    let writes = Mutex(0)
    let mark = QuarantineMark(
      write: { _ in writes.withLock { $0 += 1 } }, recorded: { _ in writes.withLock { $0 == 3 } })
    try await mark.apply(to: try file())
    #expect(writes.withLock { $0 } == 3)
  }
}
