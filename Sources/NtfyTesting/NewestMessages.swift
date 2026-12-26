import NtfyCore

extension HistoryInbox {
  /// The newest `count` messages, newest first.
  public func newestMessages(_ count: Int) async throws(NtfyError) -> [NtfyMessage] {
    try await entries(HistoryQuery(limit: count)).map(\.message)
  }
}
