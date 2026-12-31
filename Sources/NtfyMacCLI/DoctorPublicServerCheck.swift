import NtfyCore

extension DoctorChecks {
  /// Without an account there is nothing to sign in to: each topic is read once instead.
  func publicServerChecks(_ settings: Settings) async -> [DoctorCheck] {
    let topics = TopicResolver.resolve(
      selection: TopicSelection(override: settings.topics, extra: settings.extraTopics),
      discovered: []
    ).topics
    let auth = DoctorCheck("auth", .skipped, "Skipped (no account)")
    guard !topics.isEmpty else {
      return [
        DoctorCheck("server", .skipped, "Skipped (no topic to read)"), auth,
        DoctorCheck(
          "topics", .fail, "No topic to read", detail: "Add one with: ntfy-mac subscribe <topic>"),
      ]
    }
    let result = await environment.serverTester().testPublic(
      url: settings.url.absoluteString, topics: topics)
    let reachable = DoctorCheck("server", .passed, "Server reachable")
    switch result {
    case .ok:
      return [reachable, auth, topicsCheck(settings, discovered: [])]
    case .needsSignIn(let topic):
      return [
        reachable, auth,
        DoctorCheck(
          "topics", .fail, "\(topic): This topic needs a sign-in.", detail: "Run: ntfy-mac setup",
          exit: .auth),
      ]
    default:
      let skipped = DoctorCheck("topics", .skipped, "Skipped (server check failed)")
      guard let error = result.failure as? NtfyError else {
        let message = (result.failure as? CLIFailure)?.message ?? "Cannot use the server"
        return [DoctorCheck("server", .fail, message), auth, skipped]
      }
      return [.failure("server", error, "Cannot use the server"), auth, skipped]
    }
  }
}
