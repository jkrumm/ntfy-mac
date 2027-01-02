import Foundation
import NtfyCore

/// The last script failure as `script-failure.json` beside the history database, mode 600.
public struct FileScriptFailureStore: ScriptFailureRecording {
  private let url: URL

  public init(url: URL) {
    self.url = url
  }

  /// `<application support>/ntfy-mac/script-failure.json`.
  public static func defaultURL(applicationSupport: URL) -> URL {
    applicationSupport
      .appending(path: "ntfy-mac", directoryHint: .isDirectory)
      .appending(path: "script-failure.json", directoryHint: .notDirectory)
  }

  public func record(_ failure: ScriptFailure) throws(NtfyError) {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data: Data
    do {
      data = try encoder.encode(failure)
    } catch {
      throw .storage("cannot encode the script failure")
    }
    try AtomicFile.write(data, to: url)
  }

  /// Nil when no script has failed.
  public func load() throws(NtfyError) -> ScriptFailure? {
    guard let data = try AtomicFile.read(url) else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let failure = try? decoder.decode(ScriptFailure.self, from: data) else {
      throw .storage("\(url.lastPathComponent) does not decode")
    }
    return failure
  }
}
