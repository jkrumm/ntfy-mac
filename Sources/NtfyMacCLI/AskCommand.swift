import ArgumentParser
import Foundation
import NtfyCore
import NtfyIPC
import Synchronization

struct AskCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "ask", abstract: "Ask a question and print the answer.",
    discussion: """
      For scripts and agents that need a decision from the user of this Mac. Needs no server.
      Starts the app if needed, shows the question as a notification with a button per option and
      prints the option that was pressed. Without --option the options are Yes and No; otherwise
      give two or three. No answer within --timeout seconds exits 1 with the error code timeout,
      Ctrl-C with cancelled; both take the question away. While a pause, quiet hours or a meeting
      holds notifications back nothing is asked, and it exits 1 with held.
      """)

  @Argument(help: "The question, on one line; more goes in --detail.") var question: String
  @Option(name: .long, help: "An answer to offer; give two or three (default Yes and No).")
  var option: [String] = []
  @Option(name: .long, help: "More text below the question.") var detail: String?
  @Option(name: .long, help: "Who asks, shown under the question (default ntfy-mac).")
  var from: String?
  @Option(name: .long, help: "Give up after this many seconds (default 300, at most 86400).")
  var timeout: Double = Question.defaultTimeout
  @OptionGroup var output: OutputOptions

  func validate() throws {
    let asked = Question(
      question, detail: detail, sender: from, options: option, timeout: timeout)
    if let problem = asked.problem { throw ValidationError(problem) }
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let asked = try await ask(environment)
    let pending = PendingAnswer(
      question: asked.id, feed: environment.historyFeed(), clock: environment.clock,
      deadline: environment.clock.now().addingTimeInterval(timeout))
    let ending = Mutex(Ending.interrupted)
    var failure: (any Error)?
    do {
      try await environment.runUntilInterrupted {
        let answer = try await pending.wait()
        ending.withLock { $0 = answer.map(Ending.answered) ?? .timedOut }
      }
    } catch {
      failure = error
    }
    let ended = ending.withLock { $0 }
    if case .answered(let answer) = ended { return report(answer, to: asked, out) }

    await withdraw(asked.id, environment, out)
    // The press may have come before the question was gone.
    if let answer = try await pending.look() { return report(answer, to: asked, out) }
    if let failure { throw failure }
    if case .timedOut = ended {
      throw CLIFailure.runtime("timeout", "No answer within \(Int(timeout.rounded())) s.")
    }
    throw CLIFailure.runtime("cancelled", "Stopped before the question was answered.")
  }

  private func ask(_ environment: CLIEnvironment) async throws -> AskResult {
    let payload = AskPayload(
      question: question, detail: detail, from: from, options: option, timeoutSeconds: timeout)
    let request = Request(id: UUID().uuidString, command: .ask, ask: payload)
    let response = try await environment.app.send(request, launch: true)
    try response.requireKnownCommand("ask questions")
    guard let asked = try response.requireSuccess()?.ask else {
      throw CLIFailure.runtime("invalid-response", "The app did not say which question it asked.")
    }
    return asked
  }

  /// Takes the question off the screen. When that fails it still ends by itself at its timeout, so
  /// the failure is only a note.
  private func withdraw(_ id: String, _ environment: CLIEnvironment, _ out: Output) async {
    let request = Request(
      id: UUID().uuidString, command: .clear,
      clear: MessageTarget(topic: Question.topic, id: id))
    do {
      let response = try await environment.app.send(request, launch: true)
      _ = try response.requireSuccess()
    } catch {
      out.note("the question could not be cleared: \(error)")
    }
  }

  private func report(_ answer: StoredMessage, to asked: AskResult, _ out: Output) {
    let option = answer.message.body
    out.result(
      AskReport(
        id: asked.id, answer: option, askedAt: asked.askedAt, answeredAt: answer.message.time),
      text: option)
  }

  private enum Ending {
    case answered(StoredMessage)
    case timedOut
    case interrupted
  }
}

private struct AskReport: Encodable {
  let id: String
  let answer: String
  let askedAt: Date
  let answeredAt: Date
}

/// Looks for the answer to one question in the history, by its exact id.
private struct PendingAnswer: Sendable {
  let question: String
  let feed: HistoryFeed
  let clock: any NtfyCore.Clock
  let deadline: Date

  func look() async throws -> StoredMessage? {
    try await feed.inbox()?.message(
      topic: Question.topic, id: NtfyMessage.answerID(for: question))
  }

  /// Nil when the deadline passes without an answer.
  func wait() async throws -> StoredMessage? {
    while true {
      if let answer = try await look() { return answer }
      let remaining = deadline.timeIntervalSince(clock.now())
      guard remaining > 0 else { return nil }
      try await clock.sleep(for: min(HistoryFollower.defaultInterval, .seconds(remaining)))
    }
  }
}
