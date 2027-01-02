import Foundation

/// What the file system says about a script, symlinks followed.
public struct ScriptFileFacts: Sendable, Equatable {
  public let isRegularFile: Bool
  public let owner: UInt32
  /// The permission bits.
  public let mode: UInt16

  public init(isRegularFile: Bool, owner: UInt32, mode: UInt16) {
    self.isRegularFile = isRegularFile
    self.owner = owner
    self.mode = mode
  }
}

/// Starts the script of a topic.
public protocol ScriptRunning: Sendable {
  /// The user the app runs as.
  var userID: UInt32 { get }
  /// Throws when the file is missing or cannot be read.
  func facts(of path: String) throws(NtfyError) -> ScriptFileFacts
  /// Starts the file itself, never through a shell, with `input` on stdin, and returns its exit
  /// status. `variables` come on top of a minimal environment that inherits nothing. Cancelling
  /// the calling task ends the script's whole process group.
  func run(path: String, input: Data, variables: [String: String]) async throws(NtfyError) -> Int32
}

/// The last script that did not run or did not succeed. Never holds message content.
public struct ScriptFailure: Sendable, Equatable, Codable {
  public let time: Date
  public let topic: String
  public let reason: String

  public init(time: Date, topic: String, reason: String) {
    self.time = time
    self.topic = topic
    self.reason = reason
  }
}

public protocol ScriptFailureRecording: Sendable {
  func record(_ failure: ScriptFailure) throws(NtfyError)
}

/// When a script may run. Checked when it is set and again before each run.
public enum ScriptPolicy {
  /// Why the file at `path` must not be run, or nil.
  public static func fileRefusal(_ path: String, runner: any ScriptRunning) -> String? {
    guard path.hasPrefix("/") else { return "the script path is not absolute: \(path)" }
    let facts: ScriptFileFacts
    do throws(NtfyError) {
      facts = try runner.facts(of: path)
    } catch {
      return "cannot read the script \(path): \(error)"
    }
    guard facts.isRegularFile else { return "not a regular file: \(path)" }
    guard facts.mode & 0o100 != 0 else { return "not executable: \(path)" }
    guard facts.owner == runner.userID else { return "not owned by you: \(path)" }
    guard facts.mode & 0o022 == 0 else { return "writable by group or others: \(path)" }
    return nil
  }

  /// Why the connection must not start scripts, or nil. `chosenOn` is the server the script was
  /// set for.
  public static func serverRefusal(chosenOn: String?, server: URL, hasToken: Bool) -> String? {
    guard hasToken else { return "the server is read without a token" }
    guard let chosenOn, let saved = URL(string: chosenOn),
      ServerOrigin.parts(of: saved) == ServerOrigin.parts(of: server)
    else { return "the script was set for another server; set it again" }
    return nil
  }
}
