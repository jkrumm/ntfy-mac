import Foundation
import NtfyCore
import NtfyPlatform

/// The topics' scripts: may each one run now, and did one fail lately. These checks warn and never
/// fail.
extension DoctorChecks {
  private static let failureAge: TimeInterval = 7 * 86_400

  /// Empty when no topic has a script.
  func scriptChecks(_ config: Config) async -> [DoctorCheck] {
    let scripts = config.topicSettings.filter { $0.value.run != nil }.sorted { $0.key < $1.key }
    guard !scripts.isEmpty else { return [] }

    var problems: [String] = []
    let runner = PosixScriptRunner()
    let connection = try? await environment.settings(adopting: false)
    if connection == nil {
      problems.append("Could not read the connection, so the server is not checked")
    }
    for (topic, settings) in scripts {
      let refusal =
        connection.flatMap {
          ScriptPolicy.serverRefusal(
            chosenOn: settings.runOrigin, server: $0.url, hasToken: $0.token != nil)
        } ?? ScriptPolicy.fileRefusal(settings.run ?? "", runner: runner)
      if let refusal { problems.append("\(topic): \(refusal)") }
    }

    let store = FileScriptFailureStore(
      url: FileScriptFailureStore.defaultURL(
        applicationSupport: environment.paths.applicationSupport))
    do throws(NtfyError) {
      if let failure = try store.load(), config.topicSettings[failure.topic]?.run != nil,
        environment.clock.now().timeIntervalSince(failure.time) < Self.failureAge
      {
        problems.append(
          "Last failure, \(MessageText.timestamp(failure.time)), \(failure.topic): "
            + failure.reason)
      }
    } catch {
      problems.append("Script failure record unreadable: \(error.cliMessage)")
    }

    guard let first = problems.first else {
      return [DoctorCheck("scripts", .passed, "\(scripts.count) topic script(s) ready")]
    }
    let rest = problems.dropFirst().joined(separator: "; ")
    return [DoctorCheck("scripts", .warn, first, detail: rest.isEmpty ? nil : rest)]
  }
}
