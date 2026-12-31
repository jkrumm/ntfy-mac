import Foundation
import NtfyCore

/// What the menu and the windows can do. Each action refreshes afterwards, so the model is right
/// without waiting for the history signal.
extension AppModel {
  /// Acknowledges every message of the group and withdraws their notifications. A message that came
  /// after the group was read stays.
  public func done(_ group: MessageGroup) async {
    await settle([group])
  }

  /// Acknowledges everything the glance shows or counts, the older open groups too. A message that
  /// came after the glance was read stays.
  public func clear() async {
    guard let glance else { return }
    await settle(glance.open + glance.older + glance.recovered + glance.rest)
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
    await record("Not done") { handles throws(NtfyError) in
      for entry in groups.flatMap(\.messages) where !entry.isAcknowledged {
        try await handles.delivery.acknowledge(topic: entry.message.topic, id: entry.message.id)
      }
    }
    await loadGlance()
  }

  /// Holds notifications back until the choice's end. Messages still arrive and are stored.
  public func pause(_ choice: PauseChoice) async {
    let until = choice.end(from: clock.now(), calendar: calendar)
    _ = await store(pausedUntil: until, failure: "Not paused")
  }

  /// Ends a pause and shows what was held back, as far as quiet hours and meetings allow: the same
  /// recheck a `ntfy-mac resume` causes through the config watcher.
  public func resume() async {
    guard await store(pausedUntil: nil, failure: "Not resumed") else { return }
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

  private func store(pausedUntil until: Date?, failure: String) async -> Bool {
    var stored = false
    do throws(NtfyError) {
      try await config.update { $0.pausedUntil = until }
      actionFailure = nil
      stored = true
    } catch {
      noteFailure(failure, error)
    }
    await refresh()
    return stored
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
