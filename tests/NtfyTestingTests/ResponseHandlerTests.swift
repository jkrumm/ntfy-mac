import Foundation
import NtfyCore
import NtfyTesting
import Testing

@Suite struct ResponseHandlerTests {
  // A literal address that always parses.
  // swift-format-ignore: NeverForceUnwrap
  private let link = URL(string: "https://example.com/page")!

  // MARK: Body

  @Test func bodyWithURLOpensItAndMarksOpened() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(click: link)
    #expect(await rig.respond(ref, .body) == .completed)
    #expect(await rig.opener.opened == [link])
    #expect(await rig.presenter.shown.isEmpty)
    #expect(await rig.delivery.opened == [ref])
  }

  @Test func bodyWithoutURLShowsHistory() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store()
    #expect(await rig.respond(ref, .body) == .completed)
    #expect(await rig.presenter.shown == [ref])
    #expect(await rig.opener.opened.isEmpty)
    #expect(await rig.delivery.opened == [ref])
  }

  @Test func bodyFallsBackToHistoryWhenTheLinkCannotBeOpened() async throws {
    let rig = ResponseRig(openSucceeds: false)
    let ref = try await rig.store(click: link)
    await rig.respond(ref, .body)
    #expect(await rig.presenter.shown == [ref])
    #expect(await rig.delivery.opened == [ref])
  }

  @Test func disallowedSchemeInTheStoredMessageIsNeverOpened() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(click: URL(string: "file:///etc/passwd"))
    await rig.respond(ref, .body)
    #expect(await rig.opener.opened.isEmpty)
    #expect(await rig.presenter.shown == [ref])
  }

  // MARK: Tampered ids

  @Test func unknownMessageIsALoggedNoOp() async {
    let rig = ResponseRig()
    let ref = MessageRef(topic: "t", id: "forged")
    for kind in [NotificationResponse.Kind.body, .button(id: "acknowledge")] {
      guard case .ignored = await rig.respond(ref, kind) else {
        Issue.record("expected the response to be ignored")
        return
      }
    }
    #expect(await rig.delivery.opened.isEmpty)
    #expect(await rig.delivery.acknowledged.isEmpty)
    #expect(await rig.presenter.shown.isEmpty)
  }

  @Test func unknownButtonIsANoOp() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(actions: [httpAction()])
    guard case .ignored = await rig.respond(ref, .button(id: "http-nope")) else {
      Issue.record("expected the response to be ignored")
      return
    }
    #expect(await rig.runner.calls.isEmpty)
  }

  @Test func acknowledgeButtonOfAMessageWithoutReAlertIsUnknown() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(priority: .default)
    guard case .ignored = await rig.respond(ref, .button(id: "acknowledge")) else {
      Issue.record("expected the response to be ignored")
      return
    }
    #expect(await rig.delivery.acknowledged.isEmpty)
  }

  // MARK: Buttons

  @Test func acknowledgeButtonAcknowledges() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(priority: .max)
    #expect(await rig.respond(ref, .button(id: "acknowledge")) == .completed)
    #expect(await rig.delivery.acknowledged == [ref])
  }

  // MARK: The configured server

  // A literal address that always parses.
  // swift-format-ignore: NeverForceUnwrap
  private let server = URL(string: "https://ntfy.example.com")!

  private func pressOwnServerButton(_ rig: ResponseRig) async throws -> ResponseOutcome {
    let ref = try await rig.store(actions: [httpAction(url: "https://ntfy.example.com/t")])
    return await rig.respond(ref, .button(id: "http-do-it"))
  }

  @Test(arguments: [true, false])
  func ownServerOnAPrivateAddressAsksOnce(confirms: Bool) async throws {
    let rig = ResponseRig(
      confirms: confirms, server: server, hosts: StubHostResolver(["*": ["100.64.0.1"]]))
    let outcome = try await pressOwnServerButton(rig)
    #expect(outcome == (confirms ? .completed : .declined))
    #expect(
      await rig.confirmer.asked.map(\.reason) == [
        "request targets your ntfy server on a private address (ntfy.example.com)"
      ])
    #expect(await rig.runner.calls.count == (confirms ? 1 : 0))
  }

  @Test func ownServerOnAPublicAddressAsksNothing() async throws {
    let rig = ResponseRig(server: server, hosts: StubHostResolver.public8888)
    #expect(try await pressOwnServerButton(rig) == .completed)
    #expect(await rig.confirmer.asked.isEmpty)
    #expect(await rig.runner.calls.count == 1)
  }

  @Test func theOptInAsksNothingForTheOwnServer() async throws {
    var config = Config()
    config.allowPrivateNetworkActions = true
    let rig = ResponseRig(
      config: config, server: server, hosts: StubHostResolver(["*": ["100.64.0.1"]]))
    #expect(try await pressOwnServerButton(rig) == .completed)
    #expect(await rig.confirmer.asked.isEmpty)
    #expect(await rig.runner.calls.count == 1)
  }

  @Test func viewButtonOpensAndMarksRead() async throws {
    let rig = ResponseRig()
    let view = MessageAction(kind: .view, label: "Open", url: link)
    let ref = try await rig.store(actions: [view])
    #expect(await rig.respond(ref, .button(id: "view-open")) == .completed)
    #expect(await rig.opener.opened == [link])
    #expect(await rig.delivery.opened == [ref])
  }

  @Test func viewButtonThatCannotOpenDoesNotMarkRead() async throws {
    let rig = ResponseRig(openSucceeds: false)
    let view = MessageAction(kind: .view, label: "Open", url: link)
    let ref = try await rig.store(actions: [view])
    guard case .failed = await rig.respond(ref, .button(id: "view-open")) else {
      Issue.record("expected a failure")
      return
    }
    #expect(await rig.delivery.opened.isEmpty)
  }

  @Test(arguments: [false, true])
  func copyButtonWritesExactlyTheValueAndAcknowledgesOnlyWithClear(clear: Bool) async throws {
    let rig = ResponseRig()
    let value = "  12 34\n\tü "
    let copy = MessageAction(kind: .copy, label: "Copy", value: value, clear: clear)
    let ref = try await rig.store(actions: [copy])
    #expect(await rig.respond(ref, .button(id: "copy-copy")) == .completed)
    #expect(await rig.clipboard.written == [value])
    #expect(await rig.runner.calls.isEmpty)
    #expect(await rig.opener.opened.isEmpty)
    #expect(await rig.confirmer.asked.isEmpty)
    #expect(await rig.delivery.opened.isEmpty)
    #expect(await rig.delivery.acknowledged == (clear ? [ref] : []))
  }

  @Test func clickingTheBodyNeverWritesTheClipboard() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(
      actions: [MessageAction(kind: .copy, label: "Copy", value: "123456")])
    #expect(await rig.respond(ref, .body) == .completed)
    #expect(await rig.clipboard.written.isEmpty)
  }

  @Test func httpButtonWithoutConfirmationRunsAtOnce() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(actions: [httpAction()])
    #expect(await rig.respond(ref, .button(id: "http-do-it")) == .completed)
    let calls = await rig.runner.calls
    #expect(calls.map(\.url.absoluteString) == ["https://example.com/hook"])
    #expect(calls.first?.method == "POST")
    #expect(calls.first?.body == "go")
    #expect(await rig.confirmer.asked.isEmpty)
    #expect(await rig.delivery.acknowledged.isEmpty)
  }

  @Test func declinedConfirmationSendsNothing() async throws {
    let rig = ResponseRig(confirms: false)
    let ref = try await rig.store(actions: [httpAction(url: "http://192.168.1.5/x")])
    #expect(await rig.respond(ref, .button(id: "http-do-it")) == .declined)
    #expect(await rig.runner.calls.isEmpty)
    #expect(await rig.confirmer.asked.count == 1)
    #expect(await rig.confirmer.asked.first?.label == "Do it")
  }

  @Test func acceptedConfirmationRuns() async throws {
    let rig = ResponseRig(confirms: true)
    let ref = try await rig.store(actions: [httpAction(url: "http://192.168.1.5/x")])
    #expect(await rig.respond(ref, .button(id: "http-do-it")) == .completed)
    #expect(await rig.confirmer.asked.count == 1)
    #expect(await rig.runner.calls.count == 1)
  }

  @Test func runnerFailureIsReportedNotThrown() async throws {
    let rig = ResponseRig(runnerFailure: .serverUnreachable)
    let ref = try await rig.store(actions: [httpAction(clear: true)])
    #expect(await rig.respond(ref, .button(id: "http-do-it")) == .failed(.serverUnreachable))
    #expect(await rig.delivery.acknowledged.isEmpty)
  }

  @Test func clearFlagAcknowledgesAfterSuccess() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(actions: [httpAction(clear: true)])
    #expect(await rig.respond(ref, .button(id: "http-do-it")) == .completed)
    #expect(await rig.delivery.acknowledged == [ref])
  }

  @Test func anActionWithoutAHostGetsNoButtonAndNeverRuns() async throws {
    let rig = ResponseRig()
    let ref = try await rig.store(actions: [httpAction(url: "https:///nohost")])
    guard case .ignored = await rig.respond(ref, .button(id: "http-do-it")) else {
      Issue.record("expected the response to be ignored")
      return
    }
    #expect(await rig.runner.calls.isEmpty)
  }

  @Test func privateTargetOptInChangeIsHonouredAtExecutionTime() async throws {
    let rig = ResponseRig(confirms: false)
    let ref = try await rig.store(actions: [httpAction(url: "http://192.168.1.5/x")])
    await rig.config.save(Config(allowPrivateNetworkActions: true))
    #expect(await rig.respond(ref, .button(id: "http-do-it")) == .completed)
    #expect(await rig.confirmer.asked.isEmpty)
    #expect(await rig.runner.calls.count == 1)
  }
}
