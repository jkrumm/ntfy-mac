import Foundation

extension DeliveryService {
  /// Settles what an earlier run left open. The composition root calls it once after `start`.
  ///
  /// 1. Stored messages that were never shown go through `announceMissed`; one that is skipped
  ///    silently is marked notified so it is not reconsidered at every boot.
  /// 2. Unacknowledged messages at or above the re-alert threshold and younger than
  ///    `reAlertResumeLimit` resume re-alerting, with a full repeat budget.
  /// 3. Delivered notifications whose auto-dismiss time has passed are removed; the others get
  ///    a timer for the rest of it. One with a timer already is left to it, and while nobody is
  ///    there priority 3 and higher get their full time instead (`DeliveryService+Presence`).
  /// 4. Reminders that came due fire.
  public func reconcile() async {
    await reconcile(announcing: .byAge)
  }

  func reconcile(announcing announcement: Announcement) async {
    guard !stopped else { return }
    let config = await currentConfig()
    // All three run whatever the others did.
    let announced = await announceUnnotified(announcement)
    let resumed = await resumeRealerts(config)
    let expired = await expireDelivered(config)
    if announced && resumed && expired {
      recover(.reconcileRead)
    } else {
      retryAnnouncement = announcement
      fail(.reconcileRead)
    }
    await fireDueReminders()
  }

  /// False when the history could not be read, here and in the two steps below.
  private func announceUnnotified(_ announcement: Announcement) async -> Bool {
    do throws(NtfyError) {
      await announce(try await unnotifiedMessages(), as: announcement)
      return true
    } catch {
      log("unnotified messages not read: \(error)")
      await announce(unshownUnstored, as: announcement)
      return false
    }
  }

  /// Every stored message that was never shown nor acknowledged, oldest first, then those the
  /// history could not store.
  func unnotifiedMessages() async throws(NtfyError) -> [NtfyMessage] {
    var rows: [NtfyMessage] = []
    var pages = 0
    while true {
      let page = try await history.unnotified(limit: Self.reconcileLimit, offset: rows.count)
      pages += 1
      rows += page
      if page.count < Self.reconcileLimit { break }
    }
    if pages > 1 { log("reconcile read \(rows.count) unnotified messages in \(pages) pages") }
    let stored = Set(rows.map(\.ref))
    return rows + unshownUnstored.filter { !stored.contains($0.ref) }
  }

  private func resumeRealerts(_ config: Config) async -> Bool {
    guard config.reAlert else { return true }
    let threshold = Priority(clamping: config.reAlertMinPriority)
    let rows: [StoredMessage]
    do throws(NtfyError) {
      rows = try await inbox.unacknowledged(minPriority: threshold)
    } catch {
      log("unacknowledged messages not read: \(error)")
      return false
    }
    let now = clock.now()
    for stored in rows where stored.notifiedAt != nil {
      guard now.timeIntervalSince(stored.message.time) < Self.reAlertResumeLimit else { continue }
      let key = DeliveryTimers.Key(
        kind: .realert, identifier: stored.message.notificationIdentifier)
      guard !timers.has(key), !config.suppresses(stored.message),
        !stored.message.isQuestion
      else { continue }
      scheduleRealert(
        stored.message, repeatsLeft: config.reAlertMaxRepeats,
        interval: TimeInterval(config.reAlertIntervalSeconds))
    }
    return true
  }

  private func expireDelivered(_ config: Config) async -> Bool {
    let delivered = await poster.deliveredIdentifiers()
    guard !delivered.isEmpty else { return true }
    var readAll = true
    let now = clock.now()
    var expired: [String] = []
    var found = Set<String>()
    var offset = 0
    var pages = 0
    scan: while true {
      let rows: [StoredMessage]
      do throws(NtfyError) {
        rows = try await inbox.entries(HistoryQuery(limit: Self.reconcileLimit, offset: offset))
      } catch {
        log("history not read: \(error)")
        readAll = false
        break
      }
      pages += 1
      offset += rows.count
      for stored in rows {
        let identifier = stored.message.notificationIdentifier
        guard delivered.contains(identifier) else { continue }
        found.insert(identifier)
        if let gone = expire(stored, config: config, now: now) { expired.append(gone) }
        if found.count == delivered.count { break scan }
      }
      if rows.count < Self.reconcileLimit { break }
    }
    if pages > 1 { log("reconcile read \(offset) history rows in \(pages) pages") }
    if !expired.isEmpty { await poster.remove(identifiers: expired) }
    return readAll
  }

  /// Schedules the auto-dismiss of a delivered notification for the rest of its time, or returns
  /// its identifier when that time is already over. A running or held timer decides by itself.
  /// While nobody is there, priority 3 and higher are not removed: they get their full time.
  private func expire(_ stored: StoredMessage, config: Config, now: Date) -> String? {
    let identifier = stored.message.notificationIdentifier
    guard let shownAt = stored.notifiedAt, !stored.message.isQuestion,
      !timers.has(DeliveryTimers.Key(kind: .dismiss, identifier: identifier))
    else { return nil }
    let profile = PriorityProfile(
      priority: stored.message.priority.rawValue,
      config: applyingDismissOverride(to: config, for: stored.message))
    guard let after = profile.dismissAfter else { return nil }
    var remaining = shownAt.addingTimeInterval(after.timeInterval).timeIntervalSince(now)
    if !attended, stored.message.priority.rawValue >= Self.heldDismissMinPriority {
      remaining = after.timeInterval
    }
    if remaining <= 0 { return identifier }
    let ref = MessageRef(topic: stored.message.topic, id: stored.message.id)
    scheduleDismiss(
      identifier: identifier, ref: ref, priority: stored.message.priority, after: remaining,
      fullTime: after.timeInterval)
    return nil
  }
}
