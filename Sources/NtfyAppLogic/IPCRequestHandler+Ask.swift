import Foundation
import NtfyCore
import NtfyIPC

extension IPCRequestHandler {
  /// Shows a question and returns its id at once; the answer lands in the history. Nothing is
  /// asked while notifications are held back: the asker would wait for a banner nobody sees.
  func ask(_ request: Request) async -> Response {
    guard let payload = request.ask else { return badRequest(request, "ask needs a question") }
    let question = Question(
      payload.question, detail: payload.detail, sender: payload.from, options: payload.options,
      timeout: payload.timeoutSeconds)
    if let problem = question.problem { return badRequest(request, problem) }
    guard await permissions.current().isUsable else { return notAllowed(request) }
    guard let handles = await pipeline() else { return unavailable(request) }
    if let hold = await hold(on: await currentConfig(handles)) {
      return .failure(id: request.id, code: .held, message: hold.summary)
    }
    let message = question.message(
      id: "local-\(UUID().uuidString.lowercased())", at: clock.now())
    do throws(NtfyError) {
      try await handles.messages.post(message, dismissAfter: 0)
    } catch {
      return internalError(request, "ask", error)
    }
    let result = AskResult(id: message.id, askedAt: message.time)
    return .success(id: request.id, result: ResultPayload(ask: result))
  }

  private func hold(on config: Config) async -> DigestHold? {
    // Read before the state: a first reading in between then counts as unknown, not as no meeting.
    let known = await meeting?.hasReading() ?? true
    return DigestHold.current(
      config, meeting: await meeting?.current() ?? .inactive, meetingKnown: known,
      now: clock.now(), calendar: calendar)
  }

  func notAllowed(_ request: Request) -> Response {
    .failure(
      id: request.id, code: .permissionDenied,
      message: "notifications are not allowed for ntfy-mac; see `ntfy-mac doctor`")
  }
}
