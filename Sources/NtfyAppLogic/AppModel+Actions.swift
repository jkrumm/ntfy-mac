import Foundation
import NtfyCore

/// What the menu and the windows can do. Each action refreshes afterwards, so the model is right
/// without waiting for the history signal.
extension AppModel {
  /// Acknowledges the message and withdraws its notification.
  public func acknowledge(_ row: MessageRow) async {
    await record("Not acknowledged") { handles throws(NtfyError) in
      try await handles.delivery.acknowledge(topic: row.topic, id: row.key.id)
    }
  }

  /// The Acknowledge button belongs on this row: its priority needs one and it has none yet.
  public func canAcknowledge(_ row: MessageRow) -> Bool {
    acknowledgePolicy.isPending(priority: row.priority, isAcknowledged: row.isAcknowledged)
  }

  /// Acknowledges the messages that need it (`unacknowledgedCount`); the rest stay as they are.
  public func acknowledgeAll() async {
    await record("Not acknowledged") { handles throws(NtfyError) in
      let pending = try await handles.inbox.unacknowledged(
        minPriority: acknowledgePolicy.minPriority)
      for entry in pending {
        try await handles.delivery.acknowledge(topic: entry.message.topic, id: entry.message.id)
      }
    }
  }

  public func markRead(_ row: MessageRow) async {
    await record("Not marked as read") { handles throws(NtfyError) in
      try await handles.inbox.markRead(topic: row.topic, id: row.key.id)
    }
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
