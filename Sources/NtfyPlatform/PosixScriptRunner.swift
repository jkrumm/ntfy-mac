import Darwin
import Foundation
import NtfyCore
import Synchronization

/// Starts a topic's script with `posix_spawn` in a process group of its own, so ending it ends
/// everything it started.
public struct PosixScriptRunner: ScriptRunning {
  static let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

  /// How long a script has after SIGTERM before it is killed.
  private let killGrace: Double

  public init(killGrace: Double = 2) {
    self.killGrace = killGrace
  }

  public var userID: UInt32 { getuid() }

  public func facts(of path: String) throws(NtfyError) -> ScriptFileFacts {
    var info = stat()
    guard stat(path, &info) == 0 else { throw .storage(String(cString: strerror(errno))) }
    return ScriptFileFacts(
      isRegularFile: info.st_mode & S_IFMT == S_IFREG, owner: info.st_uid,
      mode: UInt16(info.st_mode & 0o7777))
  }

  private struct Child {
    var pid: pid_t = 0
    var exited = false
    var cancelled = false
  }

  public func run(
    path: String, input: Data, variables: [String: String]
  ) async throws(NtfyError) -> Int32 {
    let stdin = try Self.unlinkedFile(holding: input)
    defer { close(stdin) }
    var environment = variables
    environment["HOME"] = NSHomeDirectory()
    environment["USER"] = NSUserName()
    environment["TMPDIR"] = NSTemporaryDirectory()
    environment["PATH"] = Self.path
    let child = ChildBox()
    let grace = killGrace
    let outcome: Result<Int32, NtfyError> = await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let started: Result<pid_t, NtfyError> = child.state.withLock { state in
          guard !state.cancelled else { return .failure(.storage("cancelled")) }
          let result = Self.spawn(path, stdin: stdin, environment: environment)
          if case .success(let pid) = result { state.pid = pid }
          return result
        }
        switch started {
        case .failure(let error): continuation.resume(returning: .failure(error))
        case .success(let pid):
          DispatchQueue.global().async {
            continuation.resume(returning: .success(Self.reap(pid, child: child)))
          }
        }
      }
    } onCancel: {
      child.state.withLock { state in
        state.cancelled = true
        if state.pid > 0, !state.exited { killpg(state.pid, SIGTERM) }
      }
      DispatchQueue.global().asyncAfter(deadline: .now() + grace) {
        child.state.withLock { state in
          if state.pid > 0, !state.exited { killpg(state.pid, SIGKILL) }
        }
      }
    }
    return try outcome.get()
  }

  private final class ChildBox: Sendable {
    let state = Mutex(Child())
  }

  /// Waits for the script. The exit is seen before the process is reaped, so its group id cannot
  /// be taken by another process while it is still signalled.
  private static func reap(_ pid: pid_t, child: ChildBox) -> Int32 {
    var info = siginfo_t()
    while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1, errno == EINTR {}
    child.state.withLock { state in
      state.exited = true
      // What the script left behind goes with it, or survivors would add up run by run.
      killpg(pid, SIGKILL)
    }
    var status: Int32 = 0
    while waitpid(pid, &status, 0) == -1, errno == EINTR {}
    let signal = status & 0x7f
    return signal == 0 ? (status >> 8) & 0xff : 128 + signal
  }

  private static func spawn(
    _ path: String, stdin: Int32, environment: [String: String]
  ) -> Result<pid_t, NtfyError> {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_adddup2(&actions, stdin, 0)
    posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
    posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    var none = sigset_t()
    sigemptyset(&none)
    var all = sigset_t()
    sigfillset(&all)
    posix_spawnattr_setsigmask(&attributes, &none)
    posix_spawnattr_setsigdefault(&attributes, &all)
    posix_spawnattr_setpgroup(&attributes, 0)
    let flags =
      POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK
      | POSIX_SPAWN_SETSIGDEF
    posix_spawnattr_setflags(&attributes, Int16(flags))

    let arguments: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
    let variables: [UnsafeMutablePointer<CChar>?] =
      environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { for pointer in arguments + variables { free(pointer) } }
    var pid: pid_t = 0
    // Not `posix_spawnp`: no search path and no shell for a file without a shebang.
    let status = posix_spawn(&pid, path, &actions, &attributes, arguments, variables)
    guard status == 0 else { return .failure(.storage(String(cString: strerror(status)))) }
    return .success(pid)
  }

  /// The input as a file without a name: a script that never reads it blocks nobody.
  private static func unlinkedFile(holding data: Data) throws(NtfyError) -> Int32 {
    var template = Array(
      (NSTemporaryDirectory() as NSString).appendingPathComponent("ntfy-mac-script.XXXXXX")
        .utf8CString)
    let descriptor = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress) }
    guard descriptor >= 0 else { throw .storage("cannot create the script input") }
    _ = template.withUnsafeBufferPointer { unlink($0.baseAddress) }
    let written = data.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
    guard written == data.count, lseek(descriptor, 0, SEEK_SET) == 0 else {
      close(descriptor)
      throw .storage("cannot write the script input")
    }
    return descriptor
  }
}
