import Foundation

extension DeliveryService {
  /// True while the config holds notifications back: a manual pause, quiet hours or a meeting
  /// for a message they apply to (`message` nil stands for a summary, which has no single
  /// priority and is held by any quiet window or meeting). The held-back message stays
  /// unnotified in the history. A task is armed to reconcile once a timed hold is over; a
  /// meeting has no end time, so the meeting source's change signal wakes the service instead.
  /// `exempt` is for a local message, which neither quiet hours nor a meeting hold.
  func holdBack(_ config: Config, for message: NtfyMessage?, exempt: Bool = false) async -> Bool {
    let reading = await meetingReading()
    let now = clock.now()
    let quietEnd = quietHoldEnd(config, for: message, exempt: exempt, now: now)
    let meetingHeld = meetingHolds(
      config, reading: reading, for: message, exempt: exempt, now: now)
    let until = holdEnd(config, quietEnd: quietEnd, now: now)
    guard until != nil || meetingHeld else { return false }
    heldBack = true
    if pauseEnd(config, now: now) != nil { pauseHeldBack = true }
    if quietEnd != nil { quietHeld = true }
    if meetingHeld { meetingHeldBack = true }
    if let wake = until ?? presentingEnd(config, now: now) { armResume(at: wake) }
    return true
  }

  /// The later of the pause end and the quiet-hours end, whichever hold applies; nil when none.
  private func holdEnd(_ config: Config, quietEnd: Date?, now: Date) -> Date? {
    [pauseEnd(config, now: now), quietEnd].compactMap { $0 }.max()
  }

  private func pauseEnd(_ config: Config, now: Date) -> Date? {
    config.pausedUntil.flatMap { $0 > now ? $0 : nil }
  }

  private func quietHoldEnd(
    _ config: Config, for message: NtfyMessage?, exempt: Bool, now: Date
  ) -> Date? {
    let quiet = config.quietHours
    guard !exempt, quiet.contains(now, calendar: calendar) else { return nil }
    if quiet.urgentBypass, let message, message.priority == .max { return nil }
    return quiet.nextEnd(after: now, calendar: calendar)
  }

  /// What the meeting source says, and whether it has said anything yet.
  struct MeetingReading {
    var state = MeetingState.inactive
    var known = true

    /// A meeting holds notifications back now: the override, a detected meeting with the mode
    /// on, or, with the mode on, no reading yet (a relaunch must not announce a backlog into a
    /// meeting it has not looked at).
    func holds(_ settings: MeetingSettings, at now: Date) -> Bool {
      settings.effectiveState(detected: state, at: now).isActive
        || (settings.mode == .pause && !known)
    }
  }

  func meetingReading() async -> MeetingReading {
    guard let meeting else { return MeetingReading() }
    // `known` first: a reading that lands in between then errs on the side of holding.
    let known = await meeting.hasReading()
    return MeetingReading(state: await meeting.current(), known: known)
  }

  private func meetingHolds(
    _ config: Config, reading: MeetingReading, for message: NtfyMessage?, exempt: Bool, now: Date
  ) -> Bool {
    guard !exempt, reading.holds(config.meeting, at: now) else { return false }
    return !(config.meeting.urgentBypass && message?.priority == .max)
  }

  /// When a timed "I am presenting" override ends, so the service looks again then.
  private func presentingEnd(_ config: Config, now: Date) -> Date? {
    guard let end = config.meeting.presentingUntil, end > now, !PauseWindow.isIndefinite(end)
    else { return nil }
    return end
  }

  private func armResume(at until: Date) {
    guard !stopped else { return }
    resumeTask?.cancel()
    let wait = until.timeIntervalSince(clock.now())
    resumeTask = Task {
      do { try await clock.sleep(for: .seconds(wait)) } catch { return }
      await self.resumeIfPauseOver()
    }
  }

  /// Looks again whether the hold is over, after the config changed under the service (the pause,
  /// the meeting mode, the override). Reads the config even when nothing was held, so a rule saved
  /// since the last delivery is the one kept if the file breaks next.
  public func recheckHold() async {
    _ = await currentConfig()
    await resumeIfPauseOver()
  }

  /// Reconciles once when something was held back and the hold is over. A pause that was
  /// extended, or quiet hours that were edited, in the meantime arm the next wake-up instead; a
  /// meeting that is still going on waits for the meeting source's next change. The first look after
  /// a pause ended inside such a hold releases what the hold lets through. The wake-up runs
  /// on the injected clock, whose sleep keeps counting while the machine sleeps; the reminder
  /// poll is the backstop for a config edited to end the hold sooner.
  func resumeIfPauseOver() async {
    guard heldBack, !stopped else { return }
    let config = await currentConfig()
    let reading = await meetingReading()
    guard heldBack, !stopped else { return }
    let now = clock.now()
    let quietEnd = quietHoldEnd(config, for: nil, exempt: false, now: now)
    let until = holdEnd(config, quietEnd: quietEnd, now: now)
    if until != nil || reading.holds(config.meeting, at: now) {
      if pauseHeldBack, pauseEnd(config, now: now) == nil {
        // What the pause held was never tried against these, so they hold it from here on.
        if quietEnd != nil { quietHeld = true }
        if reading.holds(config.meeting, at: now) { meetingHeldBack = true }
        await releaseAfterPause(config, reading: reading, now: now)
      }
      guard heldBack else { return }
      if let wake = until ?? presentingEnd(config, now: now) { armResume(at: wake) }
      return
    }
    let announcement: Announcement =
      meetingHeldBack
      ? .meetingSummary
      : !quietHeld ? .byAge : config.quietHours.digest ? .summary : .each
    heldBack = false
    quietHeld = false
    meetingHeldBack = false
    pauseHeldBack = false
    resumeTask = nil
    await reconcile(announcing: announcement)
  }

  /// The pause is over but quiet hours or a meeting still hold: hands over the unnotified messages
  /// they do not apply to, which are recent priority 5 messages with the urgent bypass and local
  /// messages. The other flags stay, so the end of the hold announces the rest. The pause flag goes
  /// before the read, because the config watcher and the menu both recheck; only a failed read
  /// brings it back, so a post that keeps failing is not repeated at every poll.
  private func releaseAfterPause(_ config: Config, reading: MeetingReading, now: Date) async {
    pauseHeldBack = false
    let rows: [NtfyMessage]
    do throws(NtfyError) {
      rows = try await unnotifiedMessages()
    } catch {
      pauseHeldBack = true
      log("unnotified messages not read: \(error)")
      return
    }
    // The hold ended during the read, and its reconcile has announced these.
    guard heldBack else { return }
    for message in rows {
      let isLocal = localIdentifiers.contains(message.notificationIdentifier)
      let isRecent = now.timeIntervalSince(message.time) < Self.reAlertResumeLimit
      guard isLocal || (message.priority == .max && isRecent),
        quietHoldEnd(config, for: message, exempt: isLocal, now: now) == nil,
        !meetingHolds(config, reading: reading, for: message, exempt: isLocal, now: now)
      else { continue }
      deliver(message)
    }
  }
}

extension DeliveryService {
  /// The config as this one message sees it: its `deliverLocal` auto-dismiss, if any, in place
  /// of the configured one for its priority.
  func applyingDismissOverride(to config: Config, for message: NtfyMessage) -> Config {
    guard let seconds = dismissOverrides[message.notificationIdentifier] else { return config }
    var result = config
    result.dismiss[message.priority.rawValue] = seconds
    return result
  }
}
