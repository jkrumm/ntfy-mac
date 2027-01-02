import Foundation
import NtfyCore

/// What the menu and the windows can do. Each action refreshes afterwards, so the model is right
/// without waiting for the history signal.
extension AppModel: SenderActionReporting {
  /// Acknowledges every message of the group and withdraws their notifications. A message that came
  /// after the group was read stays.
  public func done(_ group: MessageGroup) async {
    await settle([group])
  }

  /// Acknowledges everything the glance shows or counts, the older open groups too. A message that
  /// came after the glance was read stays, and so does a question somebody still waits on.
  public func clear() async {
    guard let glance else { return }
    await settle(clearable(Self.groups(of: glance)))
  }

  /// "Read All": marks every message read that "All messages" lists, and leaves what is open open.
  public func readAll() async {
    await record("Not marked as read") { handles throws(NtfyError) in
      // An unreadable file is no empty config: its muted topics would be marked read.
      let hidden = try await config.loadChecked().hiddenFromAll
      try await handles.inbox.markAllRead { !hidden.contains($0) }
    }
    await loadGlance()
  }

  /// `clear` on a glance read now, for a caller that has no panel open; `topic` narrows it to one
  /// topic. Returns how many messages it acknowledged.
  func clearShown(topic: String?) async throws(NtfyError) -> Int {
    guard let glance = try await glanceNow(including: topic) else { throw ActionFailure.noHistory }
    var groups = clearable(Self.groups(of: glance))
    if let topic { groups = groups.filter { $0.topic == topic } }
    return try await acknowledge(groups)
  }

  private static func groups(of glance: Glance) -> [MessageGroup] {
    glance.open + glance.older + glance.recovered + glance.rest
  }

  /// What Clear takes: its notification is the place to answer a question, so only Done settles one
  /// that still waits.
  private func clearable(_ groups: [MessageGroup]) -> [MessageGroup] {
    let now = clock.now()
    return groups.filter { !$0.holdsOpenQuestion(at: now) }
  }

  /// Marks the group's messages read. Reading is not Done: an open group stays open.
  public func markRead(_ group: MessageGroup) async {
    await record("Not marked as read") { handles throws(NtfyError) in
      for entry in group.messages where !entry.isRead {
        try await handles.inbox.markRead(topic: entry.message.topic, id: entry.message.id)
      }
    }
    await loadGlance()
  }

  private func settle(_ groups: [MessageGroup]) async {
    do throws(NtfyError) {
      _ = try await acknowledge(groups)
    } catch {
      noteFailure("Not done", error)
    }
  }

  private func acknowledge(_ groups: [MessageGroup]) async throws(NtfyError) -> Int {
    guard let handles else { throw ActionFailure.noHistory }
    var count = 0
    do throws(NtfyError) {
      for entry in groups.flatMap(\.messages) where !entry.isAcknowledged {
        try await handles.delivery.acknowledge(topic: entry.message.topic, id: entry.message.id)
        count += 1
      }
    } catch {
      await refresh()
      await loadGlance()
      throw error
    }
    actionFailure = nil
    await refresh()
    await loadGlance()
    return count
  }

  /// Runs a button of a panel row: answers a question, or opens or sends what the sender's action
  /// names, after the same question as from a banner. A second press while it runs does nothing.
  public func run(_ button: PanelButton) async {
    let what = ActionFailure.action(button.label)
    guard let responses = handles?.responses else {
      return noteFailure(what, ActionFailure.noHistory)
    }
    let id = ActionID(message: button.message, index: button.index)
    guard runningActions.insert(id).inserted else { return }
    defer { runningActions.remove(id) }
    let ref = MessageRef(topic: button.message.topic, id: button.message.id)
    report(await responses.run(actionAt: button.index, of: ref), of: what)
    await refresh()
    await loadGlance()
  }

  /// Holds notifications back until the choice's end. Messages still arrive and are stored.
  public func pause(_ choice: PauseChoice) async {
    let until = choice.end(from: clock.now(), calendar: calendar)
    do throws(NtfyError) {
      try await savePause(until: until)
    } catch {
      noteFailure("Not paused", error)
    }
  }

  /// Ends a pause and shows what was held back, as far as quiet hours and meetings allow: the same
  /// recheck a `ntfy-mac resume` causes through the config watcher.
  public func resume() async {
    do throws(NtfyError) {
      try await endPause()
    } catch {
      noteFailure("Not resumed", error)
    }
  }

  /// `resume` for a caller that reports the failure itself.
  func endPause() async throws(NtfyError) {
    try await savePause(until: nil)
    await handles?.delivery.recheckHold()
  }

  /// A notification click or button that could not read or save its message. Other failures of a
  /// response (a link, a sender's action) are not shown here.
  public func noteResponse(_ outcome: ResponseOutcome) {
    guard case .failed(let error) = outcome, case .storage = error else { return }
    noteFailure("Notification not handled", error)
  }

  /// Shows that an action could not be saved.
  public func noteFailure(_ what: String, _ error: NtfyError) {
    log("\(what): \(error)")
    actionFailure = ActionFailure.text(what, error)
  }

  /// Leaves a halt or a backoff and connects now; nothing without a server.
  public func reconnect() async {
    await handles?.supervisor?.restart()
  }

  func savePause(until: Date?) async throws(NtfyError) {
    do throws(NtfyError) {
      try await config.update { $0.pausedUntil = until }
    } catch {
      await refresh()
      throw error
    }
    actionFailure = nil
    await refresh()
  }

  /// Runs a write: its success drops the line about the last failed one.
  private func record(
    _ failure: String, _ work: (PipelineHandles) async throws(NtfyError) -> Void
  ) async {
    guard let handles else { return noteFailure(failure, ActionFailure.noHistory) }
    do throws(NtfyError) {
      try await work(handles)
      actionFailure = nil
    } catch {
      noteFailure(failure, error)
    }
    await refresh()
  }
}
