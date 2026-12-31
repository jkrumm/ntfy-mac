import Foundation

/// What is going on with questions right now, so that of two presses one counts and a press never
/// crosses with the asker giving up.
struct QuestionTraffic {
  var answers: [MessageRef: Task<Result<Void, NtfyError>, Never>] = [:]
  var closing: Set<MessageRef> = []
}

extension DeliveryService {
  /// The user pressed an option of a question. While the question is open the answer is stored as a
  /// message of its own (`NtfyMessage.answerID(for:)`), which is what the asker looks for, and the
  /// question is acknowledged. A press that comes too late only takes the notification away.
  public func answer(topic: String, id: String, option: String) async throws(NtfyError) {
    let ref = MessageRef(topic: topic, id: id)
    if let running = questions.answers[ref] { return try await running.value.get() }
    if questions.closing.contains(ref) { return try await acknowledge(topic: topic, id: id) }
    let answer = Task { await storeAnswer(option, to: ref) }
    questions.answers[ref] = answer
    let result = await answer.value
    questions.answers[ref] = nil
    try result.get()
  }

  private func storeAnswer(_ option: String, to ref: MessageRef) async -> Result<Void, NtfyError> {
    do throws(NtfyError) {
      if try await isOpen(ref, offering: option) {
        let answer = NtfyMessage.answer(option, to: ref, at: clock.now())
        try await history.append(answer)
        await markNotified(answer.ref)
        await recording("acknowledge \(answer.topic)/\(answer.id)") { () async throws(NtfyError) in
          try await inbox.acknowledge(topic: answer.topic, id: answer.id)
        }
      }
      try await acknowledge(topic: ref.topic, id: ref.id)
      return .success(())
    } catch {
      return .failure(error)
    }
  }

  private func isOpen(
    _ ref: MessageRef, offering option: String
  ) async throws(NtfyError) -> Bool {
    guard let stored = try await inbox.message(topic: ref.topic, id: ref.id) else { return false }
    return stored.ackedAt == nil && !stored.message.isExpiredQuestion(at: clock.now())
      && stored.message.actions.contains { $0.kind == .answer && $0.label == option }
  }
}
