import Foundation
import NtfyCore
import NtfyIPC
import NtfyTesting
import Testing

@testable import NtfyAppLogic

/// A question from the socket to the pressed button, over the real delivery service.
private struct AskRig {
  let rig: HandlerRig
  let presenter = RecordingHistoryPresenter()

  init(config: Config = Config(), meeting: (any MeetingStateProviding)? = nil) {
    rig = HandlerRig(config: config, meeting: meeting, calendar: .greenwich)
  }

  func send(_ payload: AskPayload) async -> Response {
    await rig.send(Request(id: "1", command: .ask, ask: payload))
  }

  /// Asks and waits for the banner; returns the question.
  func ask(_ options: [String] = [], timeout: Double = 300) async throws -> MessageRef {
    let response = await send(
      AskPayload(
        question: "Deploy v2?", detail: "to production", options: options, timeoutSeconds: timeout))
    let asked = try #require(response.result?.ask)
    try #require(await rig.waitForPosts(1))
    return MessageRef(topic: "local", id: asked.id)
  }

  @discardableResult
  func press(
    _ button: String, on ref: MessageRef, service: DeliveryService? = nil
  ) async -> ResponseOutcome {
    await respond(.button(id: button), to: ref, service: service)
  }

  @discardableResult
  func respond(
    _ kind: NotificationResponse.Kind, to ref: MessageRef, service: DeliveryService? = nil
  ) async -> ResponseOutcome {
    let handler = ResponseHandler(
      delivery: service ?? rig.service, inbox: rig.history, config: rig.config,
      opener: RecordingLinkOpener(), clipboard: RecordingClipboard(), presenter: presenter,
      confirmer: ScriptedActionConfirmer(answer: true), runner: RecordingHTTPActionRunner())
    return await handler.handle(NotificationResponse(ref: ref, kind: kind))
  }

  func answer(to ref: MessageRef) async throws -> StoredMessage? {
    try await rig.history.message(topic: "local", id: "answer-\(ref.id)")
  }

  func question(_ ref: MessageRef) async throws -> StoredMessage {
    try #require(try await rig.history.message(topic: ref.topic, id: ref.id))
  }
}

extension Calendar {
  fileprivate static let greenwich: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }()
}

@Suite struct IPCAskTests {
  @Test func aQuestionIsShownWithAButtonPerOption() async throws {
    let ask = AskRig()
    let ref = try await ask.ask()
    let shown = try #require(await ask.rig.poster.posted.first)
    #expect(shown.title == "ntfy-mac")
    #expect(shown.body == "Deploy v2?\nto production")
    #expect(shown.buttons.map(\.title) == ["Yes", "No"])
    #expect(shown.dismissAfter == nil)
    let stored = try await ask.question(ref).message
    #expect(stored.priority == .high)
    #expect(stored.tags == ["question"])
    #expect(stored.expires == ask.rig.clock.now().addingTimeInterval(300))
  }

  @Test func aPressStoresTheAnswerAndSettlesTheQuestion() async throws {
    let ask = AskRig()
    let ref = try await ask.ask()
    #expect(await ask.press("answer-yes", on: ref) == .completed)
    let answer = try #require(try await ask.answer(to: ref))
    #expect(answer.message.body == "Yes")
    #expect(answer.message.priority == .low)
    #expect(answer.message.tags == ["ask-\(ref.id)"])
    #expect(answer.isAcknowledged)
    #expect(answer.notifiedAt != nil)
    #expect(try await ask.question(ref).isAcknowledged)
    #expect(await ask.rig.poster.removed.contains("local/\(ref.id)"))
    #expect(await ask.rig.poster.posted.count == 1)
  }

  @Test func twoPressesStoreOneAnswer() async throws {
    let ask = AskRig()
    let ref = try await ask.ask()
    async let first = ask.press("answer-yes", on: ref)
    async let second = ask.press("answer-no", on: ref)
    _ = await (first, second)
    let answer = try #require(try await ask.answer(to: ref)).message.body
    #expect(["Yes", "No"].contains(answer))
    await ask.press(answer == "Yes" ? "answer-no" : "answer-yes", on: ref)
    #expect(try await ask.answer(to: ref)?.message.body == answer)
    #expect(await ask.rig.history.count(HistoryQuery(topic: "local")) == 2)
  }

  @Test func aPressAfterTheClearWritesNothing() async throws {
    let ask = AskRig()
    let ref = try await ask.ask()
    let cleared = await ask.rig.send(
      Request(id: "2", command: .clear, clear: MessageTarget(topic: "local", id: ref.id)))
    #expect(cleared.status == .success)
    await ask.press("answer-yes", on: ref)
    #expect(try await ask.answer(to: ref) == nil)
  }

  /// The asker was killed, so nobody cleared the question.
  @Test func aPressAfterTheTimeoutOnlyClears() async throws {
    let ask = AskRig()
    let ref = try await ask.ask(timeout: 60)
    ask.rig.clock.advance(by: .seconds(60))
    await ask.press("answer-yes", on: ref)
    #expect(try await ask.answer(to: ref) == nil)
    #expect(try await ask.question(ref).isAcknowledged)
    #expect(await ask.rig.poster.removed.contains("local/\(ref.id)"))
  }

  /// The clear arrives while the answer is being stored and waits for it.
  @Test func aClearDoesNotOvertakeAnAnswer() async throws {
    let ask = AskRig()
    let ref = try await ask.ask()
    let service = ask.rig.service
    let clears = AsyncStream<Task<Void, any Error>>.makeStream()
    await ask.rig.history.setBeforeMessage { id in
      guard id == ref.id else { return }
      clears.continuation.yield(
        Task { try await service.dismiss(topic: ref.topic, sequenceID: ref.id) })
      _ = await service.currentConfig()
    }
    try await service.answer(topic: ref.topic, id: ref.id, option: "Yes")
    await ask.rig.history.setBeforeMessage(nil)
    clears.continuation.finish()
    for await clear in clears.stream { try await clear.value }
    #expect(try await ask.answer(to: ref)?.message.body == "Yes")
  }

  @Test func aClickOnTheBodyReadsTheQuestionAndLeavesItOpen() async throws {
    let ask = AskRig()
    let ref = try await ask.ask()
    #expect(await ask.respond(.body, to: ref) == .completed)
    #expect(await ask.presenter.shown == [ref])
    let question = try await ask.question(ref)
    #expect(question.isRead)
    #expect(!question.isAcknowledged)
    await ask.press("answer-yes", on: ref)
    #expect(try await ask.answer(to: ref)?.message.body == "Yes")
  }

  @Test func aNewPipelineKeepsTheQuestionAnswerable() async throws {
    let ask = AskRig()
    let ref = try await ask.ask()
    let rig = ask.rig
    let next = DeliveryService(
      poster: rig.poster, history: rig.history, inbox: rig.history, config: rig.config,
      clock: rig.clock)
    rig.clock.advance(by: .seconds(120))
    await next.reconcile()
    #expect(!(await rig.poster.removed.contains("local/\(ref.id)")))
    await ask.press("answer-no", on: ref, service: next)
    #expect(try await ask.answer(to: ref)?.message.body == "No")
  }

  /// The app ended between storing and showing: an open question is shown by itself, an expired
  /// one never.
  @Test func aRestartShowsOnlyQuestionsThatAreStillOpen() async throws {
    let rig = HandlerRig()
    let now = rig.clock.now()
    try await rig.history.append(
      Question("Late?", timeout: 60).message(id: "late", at: now.addingTimeInterval(-90)))
    try await rig.history.append(
      Question("Open?", timeout: 600).message(id: "open", at: now.addingTimeInterval(-90)))
    await rig.service.reconcile()
    #expect(await rig.waitForPosts(1))
    #expect(await rig.poster.postedIDs == ["open"])
    #expect(await rig.poster.summaries.isEmpty)
    #expect(try await rig.history.message(topic: "local", id: "late")?.notifiedAt != nil)
  }

  @Test(arguments: Hold.allCases) fileprivate func aHoldAsksNothing(_ hold: Hold) async throws {
    let ask = AskRig(config: hold.config, meeting: hold.meeting)
    let response = await ask.send(AskPayload(question: "Deploy?", timeoutSeconds: 300))
    #expect(response.code == .held)
    #expect(try #require(response.message).contains(hold.end))
    #expect(await ask.rig.history.count(HistoryQuery()) == 0)
    #expect(await ask.rig.poster.attempts == 0)
  }

  @Test func whatCannotBeAskedIsABadRequest() async {
    let ask = AskRig()
    for options in [["A"], ["A", "B", "C", "D"], ["A", " "], ["A", "A"]] {
      let response = await ask.send(
        AskPayload(question: "Which?", options: options, timeoutSeconds: 300))
      #expect(response.code == .badRequest, "\(options)")
    }
    #expect(await ask.send(AskPayload(question: " ", timeoutSeconds: 300)).code == .badRequest)
    #expect(await ask.rig.send(Request(id: "1", command: .ask)).code == .badRequest)
  }

  @Test func withoutPermissionNothingIsAsked() async {
    let rig = HandlerRig(permission: .init(authorization: .denied))
    let response = await rig.send(
      Request(id: "1", command: .ask, ask: AskPayload(question: "Go?", timeoutSeconds: 300)))
    #expect(response.code == .permissionDenied)
    #expect(await rig.history.count(HistoryQuery()) == 0)
  }
}

/// Every hold of `DigestHold`; the clock starts at 22:13 UTC on 2023-11-14.
private enum Hold: CaseIterable {
  case pause, endlessPause, quietHours, presenting, meeting, unknownMeeting

  private static let start = FakeClock().now()

  var config: Config {
    switch self {
    case .pause: Config(pausedUntil: Self.start.addingTimeInterval(107))
    case .endlessPause: Config(pausedUntil: PauseWindow.indefinite)
    case .quietHours: Config(quietHours: QuietHours(enabled: true))
    case .presenting:
      Config(meeting: MeetingSettings(presentingUntil: Self.start.addingTimeInterval(107)))
    case .meeting, .unknownMeeting: Config(meeting: MeetingSettings(mode: .pause))
    }
  }

  var meeting: (any MeetingStateProviding)? {
    switch self {
    case .meeting: ManualMeetingState(.active(.app("Zoom")))
    case .unknownMeeting: UnreadMeeting()
    default: nil
    }
  }

  var end: String {
    switch self {
    case .pause, .presenting: Self.start.addingTimeInterval(107).formatted(.iso8601)
    case .endlessPause: "until you resume"
    case .quietHours: "2023-11-15T07:00:00Z"
    case .meeting: "Zoom"
    case .unknownMeeting: "not known yet"
    }
  }
}

/// Nobody has looked yet whether a meeting is on.
private struct UnreadMeeting: MeetingStateProviding {
  func current() async -> MeetingState { .inactive }
  func hasReading() async -> Bool { false }
  func changes() -> AsyncStream<MeetingState> { AsyncStream { $0.finish() } }
}
