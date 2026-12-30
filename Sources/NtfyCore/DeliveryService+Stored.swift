/// Messages that were handed over before the history could store them (`MessageIngest`).
extension DeliveryService {
  public func unstored(_ messages: [NtfyMessage]) {
    unstoredMessages += messages
    unstoredMessages.removeFirst(max(unstoredMessages.count - RecentRefs.defaultCapacity, 0))
  }

  public func unstoredMessage(_ ref: MessageRef) -> NtfyMessage? {
    unstoredMessages.first { $0.ref == ref }
  }

  /// What the end of a hold still has to announce.
  var unshownUnstored: [NtfyMessage] {
    unstoredMessages.filter { !settled.contains($0.ref) }
  }

  /// While such a message was unstored, `markNotified` found no row, so what was shown is known only
  /// from `settled`. What is still queued, on its own or in a summary, records itself once it is
  /// posted.
  public func stored(_ messages: [NtfyMessage]) async {
    var unshown: [NtfyMessage] = []
    let refs = Set(messages.map(\.ref))
    unstoredMessages.removeAll { refs.contains($0.ref) }
    for message in messages {
      if acknowledgedUnstored.contains(message.ref) { await acknowledgeStored(message.ref) }
      if settled.contains(message.ref) {
        await markNotified(message.ref)
      } else if isInSummary(message.ref) {
        continue
      } else if await isVisible(message) {
        unshown.append(message)
      }
    }
    guard !unshown.isEmpty else { return }
    await announceMissed(unshown)
  }

  /// Hands over an acknowledgement given before the history had the message, or its re-alerts would
  /// start again.
  private func acknowledgeStored(_ ref: MessageRef) async {
    do throws(NtfyError) {
      try await inbox.acknowledge(topic: ref.topic, id: ref.id)
    } catch {
      log("acknowledge \(ref.topic)/\(ref.id) not recorded: \(error)")
    }
  }

  /// A summary that is queued, or being posted right now, stands for the message.
  private func isInSummary(_ ref: MessageRef) -> Bool {
    summaryInFlight.contains(ref)
      || queue.contains {
        guard case .summary(_, _, let covers, _) = $0 else { return false }
        return covers.contains(ref)
      }
  }

  /// False for a message that a newer one replaced: announcing it would take that one's place.
  private func isVisible(_ message: NtfyMessage) async -> Bool {
    do throws(NtfyError) {
      return try await inbox.message(topic: message.topic, id: message.id) != nil
    } catch {
      log("history not read, showing the message: \(error)")
      return true
    }
  }
}
