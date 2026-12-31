/// Who else may speak for missed messages: the away digest.
public protocol MissedSummaryOwner: Sendable {
  /// Asked before the summary of missed messages is queued. True: the caller says it itself.
  func claims() async -> Bool
}

/// The one notification that stands for a batch of missed messages.
extension DeliveryService {
  /// From now on a summary that `owner` claims is not posted.
  public func setSummaryOwner(_ owner: any MissedSummaryOwner) {
    summaryOwner = owner
  }

  /// Queues the summary of `messages`, or only marks them notified when the owner claims them.
  func summarize(
    _ messages: [NtfyMessage], count: Int, oldestTopic: String, cause: MissedSummaryCause
  ) async {
    let covers = messages.map(\.ref)
    await retire(replacedBy: messages)
    if await summaryOwner?.claims() == true {
      for ref in covers { await markNotified(ref) }
      return
    }
    queue.enqueue(.summary(count: count, oldestTopic: oldestTopic, covers: covers, cause: cause))
    startDraining()
  }
}
