import Foundation

extension DeliveryService {
  enum Outcome { case posted, failed, skipped }

  func startDraining() {
    guard drainTask == nil, !stopped, !queue.isEmpty else { return }
    drainTask = Task { await self.drain() }
  }

  /// Posts one item at a time, `minimumInterval` apart, until the queue is empty. Sleeps only
  /// while it waits for the pacing; an idle service has no task here.
  private func drain() async {
    while !Task.isCancelled, !queue.isEmpty {
      let wait = queue.delay(at: clock.now())
      if wait > 0 {
        do { try await clock.sleep(for: .seconds(wait)) } catch { break }
        continue
      }
      guard var item = queue.next() else { break }
      item.attempts += 1
      let outcome = await post(item)
      if outcome != .skipped { queue.recordAttempt(at: clock.now()) }
      await retryOrDrop(item, after: outcome)
      dropAbandonedReminders()
    }
    drainTask = nil
  }

  private func retryOrDrop(_ item: DeliveryQueue.Item, after outcome: Outcome) async {
    guard outcome == .failed, !stopped, !Task.isCancelled else { return }
    guard item.attempts < item.maxAttempts else {
      log("notification given up after \(item.attempts) attempts; it stays unnotified")
      if case .message(let message, _) = item.payload { retryReminder(message.ref) }
      await keepReAlertChainAlive(item)
      return
    }
    queue.requeue(item)
  }

  /// A re-alert that could not be shown does not end the chain: the next tick tries again.
  private func keepReAlertChainAlive(_ item: DeliveryQueue.Item) async {
    guard case .message(let message, let repeatsLeft?) = item.payload else { return }
    let config = await currentConfig()
    guard !stopped else { return }
    scheduleRealert(
      message, repeatsLeft: repeatsLeft, interval: TimeInterval(config.reAlertIntervalSeconds))
  }

  private func post(_ item: DeliveryQueue.Item) async -> Outcome {
    switch item.payload {
    case .message(let message, let repeatsLeft):
      return await postMessage(message, repeatsLeft: repeatsLeft)
    case .summary(let count, let oldestTopic, let covers, let cause):
      return await postSummary(count: count, oldestTopic: oldestTopic, covers: covers, cause: cause)
    }
  }

  private func postMessage(_ message: NtfyMessage, repeatsLeft: Int?) async -> Outcome {
    let ref = MessageRef(topic: message.topic, id: message.id)
    inFlight = InFlight(ref: ref, identifier: message.notificationIdentifier)
    let loaded = await currentConfig()
    guard inFlight?.fate == .keep else {
      inFlight = nil
      return .skipped
    }
    let isLocal = localIdentifiers.contains(message.notificationIdentifier)
    if !isLocal, loaded.suppresses(message) {
      inFlight = nil
      await discard(message, ref: ref, repeating: repeatsLeft != nil)
      return .skipped
    }
    let held = await holdBack(loaded, for: message, exempt: isLocal)
    // holdBack suspends on the meeting state; a response may have settled the message meanwhile.
    guard !held, inFlight?.fate == .keep else {
      inFlight = nil
      return .skipped
    }
    let config = applyingDismissOverride(to: loaded, for: message)
    let content = DeliveryPolicy.content(for: message, config: config)
    do throws(NtfyError) {
      try await poster.post(content)
    } catch {
      log("notification \(content.identifier) not posted: \(error)")
      let overtaken = inFlight?.fate != .keep
      inFlight = nil
      return overtaken ? .skipped : .failed
    }
    let fate = inFlight?.fate ?? .keep
    inFlight = nil
    guard fate == .keep else {
      if fate == .withdrawn { await poster.remove(identifiers: [content.identifier]) }
      await settleReminder(ref)
      return .posted
    }
    trace(
      "delivery: posted priority \(message.priority.rawValue)"
        + (repeatsLeft == nil ? "" : ", re-alert, \(repeatsLeft ?? 0) left")
        + (attended ? "" : ", while away"))
    startTimers(for: content, message: message, repeatsLeft: repeatsLeft, config: config)
    if repeatsLeft == nil {
      await markNotified(ref)
      await settleReminder(ref)
    }
    return .posted
  }

  /// A suppressed message is settled without a notification: marked notified (a re-alert already
  /// was) and, if it was a snoozed reminder, cleared. A suppressed update also takes the shown
  /// notification of its sequence with it, unless a newer version is queued; a re-alert or a
  /// reminder is not an update.
  private func discard(_ message: NtfyMessage, ref: MessageRef, repeating: Bool) async {
    let identifier = message.notificationIdentifier
    log("notification \(identifier) suppressed by the topic settings")
    let isUpdate = !repeating && !queuedReminders.contains(ref)
    if !repeating { await markNotified(ref) }
    await settleReminder(ref)
    guard isUpdate, !queue.contains(where: { $0.identifier == identifier }) else { return }
    await retire(replacedBy: [message])
  }

  private func postSummary(
    count: Int, oldestTopic: String, covers: [MessageRef], cause: MissedSummaryCause
  ) async -> Outcome {
    summaryInFlight = covers
    defer { summaryInFlight = [] }
    if await holdBack(await currentConfig(), for: nil) { return .skipped }
    do throws(NtfyError) {
      try await poster.postMissedSummary(count: count, oldestTopic: oldestTopic, cause: cause)
    } catch {
      log("missed-message summary not posted: \(error)")
      return .failed
    }
    for ref in covers { await markNotified(ref) }
    return .posted
  }
}
