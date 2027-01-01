import Foundation

/// One timer for everything that has a time: the next reminder, the end of a pause or of quiet
/// hours, and the retry of what failed. With none of them there is no timer and nothing wakes.
extension DeliveryService {
  /// What failed and is tried again until it works.
  enum Trouble: Hashable {
    /// A reminder whose notification was not posted.
    case post(MessageRef)
    /// A reminder that was shown and not cleared.
    case clear(MessageRef)
    case reminderRead
    case reconcileRead
    case holdRead
  }

  /// What a user or the CLI changed may be a reminder: stores it, fires it when it is due already
  /// and arms the timer for it.
  public func remind(topic: String, id: String, until: Date) async throws(NtfyError) {
    try await inbox.snooze(topic: topic, id: id, until: until)
    let ref = MessageRef(topic: topic, id: id)
    unclearedReminders[ref] = nil
    recover(.post(ref))
    recover(.clear(ref))
    await refreshReminders()
  }

  /// Looks at the holds, at a reconcile that is waiting to be retried and at the reminders, then
  /// arms the timer. Every hold is rechecked here and due reminders fire even while another hold is
  /// still on: the end of one hold hands over only what was never shown, and a priority 5 reminder
  /// must not wait for the last one.
  func wake() async {
    await resumeIfPauseOver()
    if troubles.contains(.reconcileRead), retryAt == nil {
      await reconcile(announcing: retryAnnouncement)
    } else if started {
      await fireDueReminders()
    }
    arm()
  }

  /// Reads the reminders again after the history changed under them.
  func refreshReminders() async {
    guard started else { return }
    await fireDueReminders()
  }

  /// Replaces the sleeping timer with one for the earliest thing ahead, or with none. A date that
  /// already passed wakes once: `timerFired` forgets it before anything is read again.
  func arm() {
    guard !stopped else { return }
    sleepTask?.cancel()
    sleepTask = nil
    wakeGeneration += 1
    let dates = [resumeAt] + (started ? [nextReminderAt, retryAt] : [])
    guard let next = dates.compactMap({ $0 }).min() else { return }
    let generation = wakeGeneration
    let wait = max(next.timeIntervalSince(clock.now()), 0)
    sleepTask = Task {
      do { try await clock.sleep(for: .seconds(wait)) } catch { return }
      await self.timerFired(generation)
    }
  }

  private func timerFired(_ generation: Int) async {
    guard generation == wakeGeneration, let task = sleepTask else { return }
    // Kept apart from here on, so that arming again does not cancel the work it is doing.
    sleepTask = nil
    firedTasks[generation] = task
    let now = clock.now()
    resumeAt = resumeAt.flatMap { $0 > now ? $0 : nil }
    retryAt = retryAt.flatMap { $0 > now ? $0 : nil }
    nextReminderAt = nextReminderAt.flatMap { $0 > now ? $0 : nil }
    await wake()
    firedTasks[generation] = nil
  }

  // MARK: Retries

  func fail(_ trouble: Trouble) {
    troubles.insert(trouble)
    guard retryAt == nil else { return }
    let delay = Self.retryDelays[min(retries, Self.retryDelays.count - 1)]
    retries += 1
    retryAt = clock.now().addingTimeInterval(delay.timeInterval)
    arm()
  }

  func recover(_ trouble: Trouble) {
    guard troubles.remove(trouble) != nil, troubles.isEmpty else { return }
    retries = 0
    retryAt = nil
    arm()
  }

  // MARK: Reminders

  /// Queues every reminder that came due and notes when the next one is. A reminder is cleared in
  /// the history only after its post succeeded (`settleReminder`); a failed or interrupted post
  /// leaves it due. One whose clearing failed is not shown twice: it is only cleared again.
  /// A call while this runs makes it run once more, since it may have missed what that call saw.
  func fireDueReminders() async {
    guard !stopped else { return }
    guard !isFiringReminders else {
      fireAgain = true
      return
    }
    isFiringReminders = true
    defer { isFiringReminders = false }
    repeat {
      fireAgain = false
      await fireOnce()
    } while fireAgain && !stopped
    arm()
  }

  private func fireOnce() async {
    let now = clock.now()
    let due: [StoredMessage]
    do throws(NtfyError) {
      due = try await inbox.dueReminders(now: now)
      nextReminderAt = try await inbox.nextReminder(after: now)
    } catch {
      log("reminders not read: \(error)")
      fail(.reminderRead)
      return
    }
    recover(.reminderRead)
    forgetReminders(besides: Set(due.map(\.message.ref)))
    for stored in due {
      let ref = stored.message.ref
      let time = stored.remindAt ?? now
      if let shown = unclearedReminders[ref], time <= shown {
        await clearReminder(ref, through: shown)
        continue
      }
      // The read was taken before this clear committed: the reminder is shown already.
      if let cleared = clearedReminders[ref], time <= cleared { continue }
      // A time set again that is due while the older post still waits is shown by that post.
      if let queued = queuedReminders[ref] {
        queuedReminders[ref] = max(queued, time)
        continue
      }
      queuedReminders[ref] = time
      deliver(stored.message)
    }
  }

  /// Drops the retries of reminders that are not due any more: acknowledged, deleted or moved.
  private func forgetReminders(besides due: Set<MessageRef>) {
    unclearedReminders = unclearedReminders.filter { due.contains($0.key) }
    clearedReminders = clearedReminders.filter { due.contains($0.key) }
    for trouble in troubles {
      switch trouble {
      case .post(let ref), .clear(let ref):
        if !due.contains(ref) { recover(trouble) }
      case .reminderRead, .reconcileRead, .holdRead: break
      }
    }
  }

  /// Called when a post of `ref` went through: clears its reminder if it was one. It stays queued
  /// while the clear runs, so a wake that reads it as due meanwhile takes it as shown. A time set
  /// again since then is later than the one shown: that one is not shown yet, so it is fired.
  func settleReminder(_ ref: MessageRef) async {
    guard let shown = queuedReminders[ref] else { return }
    recover(.post(ref))
    await clearReminder(ref, through: shown)
    guard let current = queuedReminders.removeValue(forKey: ref), current > shown else { return }
    await fireDueReminders()
  }

  /// Called when a post was given up: a reminder is tried again later.
  func retryReminder(_ ref: MessageRef) {
    guard queuedReminders[ref] != nil else { return }
    fail(.post(ref))
  }

  /// Forgets reminders whose post will not happen (given up, superseded, withdrawn).
  func dropAbandonedReminders() {
    queuedReminders = queuedReminders.filter { isPending($0.key) }
  }

  private func clearReminder(_ ref: MessageRef, through shown: Date) async {
    do throws(NtfyError) {
      try await inbox.clearReminder(topic: ref.topic, id: ref.id, through: shown)
      unclearedReminders[ref] = nil
      clearedReminders[ref] = shown
      recover(.clear(ref))
    } catch {
      unclearedReminders[ref] = shown
      log("reminder \(ref.topic)/\(ref.id) not cleared: \(error)")
      fail(.clear(ref))
    }
  }
}
