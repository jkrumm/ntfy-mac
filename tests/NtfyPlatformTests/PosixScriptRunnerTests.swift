import Foundation
import NtfyCore
import NtfyPlatform
import Testing

@Suite final class PosixScriptRunnerTests {
  private let directory = TempDirectory()

  private func script(_ body: String) throws -> String {
    try directory.write("#!/bin/sh\n\(body)\n", to: "script")
    let url = directory.file("script")
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    return url.path
  }

  private struct PipeRead: Equatable {
    let first: String
    /// Every process holding the pipe went away within ten seconds.
    let closed: Bool
  }

  private static func readToEnd(
    _ pipe: String, afterFirst: @escaping @Sendable () -> Void = {}
  ) async -> PipeRead {
    await withCheckedContinuation { continuation in
      DispatchQueue.global().async {
        guard let handle = FileHandle(forReadingAtPath: pipe) else {
          return continuation.resume(returning: PipeRead(first: "", closed: false))
        }
        let first = String(bytes: handle.availableData, encoding: .utf8) ?? ""
        afterFirst()
        let ended = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
          while !handle.availableData.isEmpty {}
          ended.signal()
        }
        let closed = ended.wait(timeout: .now() + 10) == .success
        continuation.resume(returning: PipeRead(first: first, closed: closed))
      }
    }
  }

  @Test func theScriptReadsStandardInputAndItsVariables() async throws {
    let out = directory.url.appending(path: "out").path
    let path = try script("{ cat; echo; echo \"$NTFY_TITLE\"; echo \"$PATH\"; } > '\(out)'")
    let runner = PosixScriptRunner()
    #expect(ScriptPolicy.fileRefusal(path, runner: runner) == nil)
    let status = try await runner.run(
      path: path, input: Data("{\"id\":1}".utf8), variables: ["NTFY_TITLE": "$(touch x)"])
    #expect(status == 0)
    let lines = try String(contentsOfFile: out, encoding: .utf8).split(separator: "\n")
    #expect(
      lines.map(String.init) == [
        "{\"id\":1}", "$(touch x)",
        "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
      ])
  }

  @Test func theExitStatusIsReturned() async throws {
    let path = try script("exit 3")
    #expect(try await PosixScriptRunner().run(path: path, input: Data(), variables: [:]) == 3)
  }

  /// The script's child holds the pipe open too, so the read ends only once the group is gone.
  @Test func cancellingEndsTheWholeProcessGroup() async throws {
    let pipe = directory.file("pipe").path
    let path = try script("trap '' TERM; exec 3> '\(pipe)'; /bin/sleep 600 & echo up >&3; wait")
    try #require(mkfifo(pipe, 0o600) == 0)
    let run = Task {
      try await PosixScriptRunner(killGrace: 0.1).run(path: path, input: Data(), variables: [:])
    }
    let read = await Self.readToEnd(pipe) { run.cancel() }
    #expect(read == PipeRead(first: "up\n", closed: true))
    #expect(try await run.value == 128 + SIGKILL)
  }

  /// The child left behind holds the pipe open, so the read ends only once it is gone.
  @Test func aChildTheScriptLeavesBehindIsEnded() async throws {
    let pipe = directory.file("pipe").path
    let path = try script("exec 3> '\(pipe)'; /bin/sleep 60 & echo up >&3")
    try #require(mkfifo(pipe, 0o600) == 0)
    async let read = Self.readToEnd(pipe)
    #expect(try await PosixScriptRunner().run(path: path, input: Data(), variables: [:]) == 0)
    #expect(await read == PipeRead(first: "up\n", closed: true))
  }

  @Test func aFileWithoutAShebangDoesNotStart() async throws {
    try directory.write("echo no shebang", to: "plain")
    let url = directory.file("plain")
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    await #expect(throws: NtfyError.self) {
      try await PosixScriptRunner().run(path: url.path, input: Data(), variables: [:])
    }
  }
}
