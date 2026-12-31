import Foundation

extension DeliveryService {
  /// Starts what runs after a successful post: the auto-dismiss and the re-alert chain.
  func startTimers(
    for content: NotificationContent, message: NtfyMessage, repeatsLeft: Int?, config: Config
  ) {
    timers.cancel(identifier: content.identifier)
    if let after = content.dismissAfter {
      scheduleDismiss(
        identifier: content.identifier, ref: content.messageRef, priority: message.priority,
        after: after.timeInterval, fullTime: after.timeInterval)
    }
    guard content.requiresAcknowledge else { return }
    if !attended { owedWhileAway.insert(content.identifier) }
    scheduleRealert(
      message, repeatsLeft: repeatsLeft ?? config.reAlertMaxRepeats,
      interval: TimeInterval(config.reAlertIntervalSeconds))
  }

  /// Runs for `after`; one held in the dark starts over with `fullTime`.
  func scheduleDismiss(
    identifier: String, ref: MessageRef, priority: Priority, after: TimeInterval,
    fullTime: TimeInterval
  ) {
    guard !stopped else { return }
    let key = DeliveryTimers.Key(kind: .dismiss, identifier: identifier)
    timers.schedule(key, ref: ref, after: .seconds(after), clock: clock) { generation in
      await self.dismissFired(
        key,
        held: HeldDismissal(
          generation: generation, ref: ref, priority: priority, fullTime: fullTime))
    }
  }

  func scheduleRealert(_ message: NtfyMessage, repeatsLeft: Int, interval: TimeInterval) {
    guard !stopped, repeatsLeft > 0 else { return }
    let key = DeliveryTimers.Key(kind: .realert, identifier: message.notificationIdentifier)
    let ref = MessageRef(topic: message.topic, id: message.id)
    timers.schedule(key, ref: ref, after: .seconds(interval), clock: clock) { generation in
      await self.realertFired(message, key: key, generation: generation, repeatsLeft: repeatsLeft)
    }
  }

  private func dismissFired(_ key: DeliveryTimers.Key, held: HeldDismissal) async {
    if !attended, held.priority.rawValue >= Self.heldDismissMinPriority {
      if timers.isCurrent(key, generation: held.generation) { heldDismissals[key] = held }
      return
    }
    guard timers.finish(key, generation: held.generation) else { return }
    await poster.remove(identifiers: [key.identifier])
  }

  /// Queues one more post of the message. The config is read now, so switching re-alert off
  /// stops the chain at its next tick; the post's own success schedules the tick after it.
  private func realertFired(
    _ message: NtfyMessage, key: DeliveryTimers.Key, generation: Int, repeatsLeft: Int
  ) async {
    guard timers.isCurrent(key, generation: generation) else { return }
    let config = await currentConfig()
    guard timers.finish(key, generation: generation), config.reAlert, !stopped else { return }
    guard attended else {
      owedWhileAway.insert(key.identifier)
      trace("delivery: re-alert held, nobody at the Mac")
      return
    }
    queue.enqueue(.message(message, repeatsLeft: repeatsLeft - 1))
    startDraining()
  }
}
