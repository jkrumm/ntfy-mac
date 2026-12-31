import Foundation
import NtfyCore
import NtfyTesting
import Testing

@testable import NtfyAppLogic

@MainActor @Suite struct HistoryModelRemoteActionTests {
  private let key = MessageKey(topic: "alerts", id: "a")

  /// A History window whose pipeline can run a sender's action over recording fakes.
  private struct Rig {
    let history: HistoryModelRig
    let runner: RecordingHTTPActionRunner
    let confirmer: ScriptedActionConfirmer
    let opener: RecordingLinkOpener
  }

  private func rig(
    _ actions: [MessageAction], confirms: Bool = true, failure: NtfyError? = nil,
    opens: Bool = true, running custom: (any HTTPActionRunning)? = nil
  ) async -> Rig {
    let history = HistoryModelRig()
    let runner = RecordingHTTPActionRunner(failingWith: failure)
    let confirmer = ScriptedActionConfirmer(answer: confirms)
    let opener = RecordingLinkOpener(succeeds: opens)
    let pipeline = history.pipeline
    let handler = ResponseHandler(
      delivery: pipeline.delivery, inbox: pipeline.history, config: pipeline.config,
      opener: opener, clipboard: RecordingClipboard(), presenter: RecordingHistoryPresenter(),
      confirmer: confirmer,
      runner: custom ?? runner)
    history.source.set(
      PipelineHandles(
        store: pipeline.history, delivery: pipeline.delivery, supervisor: nil,
        attachments: pipeline.attachments, responses: handler))
    await history.add("a", priority: .max, actions: actions)
    await history.start()
    await history.model.select(key)
    return Rig(history: history, runner: runner, confirmer: confirmer, opener: opener)
  }

  private func http(
    _ label: String = "Restart", url: String = "https://example.com/hook",
    method: String? = nil, headers: [String: String] = [:], body: String? = nil,
    clear: Bool = false
  ) -> MessageAction {
    MessageAction(
      kind: .http, label: label, url: URL(string: url), method: method, headers: headers,
      body: body, clear: clear)
  }

  @Test func anHTTPActionSendsExactlyItsMethodHeadersAndBody() async throws {
    let rig = await rig([http(method: "PUT", headers: ["X-A": "1"], body: "go")])
    await rig.history.model.perform(actionAt: 0, of: key)
    let url = try #require(URL(string: "https://example.com/hook"))
    #expect(
      await rig.runner.calls == [
        HTTPCall(url: url, method: "PUT", headers: ["X-A": "1"], body: "go")
      ])
    #expect(await rig.confirmer.asked.isEmpty)
    #expect(rig.history.model.actionStates[ActionID(message: key, index: 0)] == .done)
    rig.history.model.stop()
  }

  @Test func aCopySaysCopiedForAMoment() async {
    let rig = await rig([MessageAction(kind: .copy, label: "Copy code", value: "123456")])
    let id = ActionID(message: key, index: 0)
    await rig.history.model.perform(actionAt: 0, of: key)
    guard case .copied = rig.history.model.actionStates[id] else {
      Issue.record("expected copied")
      return
    }
    #expect(await rig.history.eventually { rig.history.pipeline.clock.sleeperCount == 1 })
    rig.history.pipeline.clock.advance(by: .seconds(2))
    #expect(await rig.history.eventually { rig.history.model.actionStates[id] == nil })
    rig.history.model.stop()
  }

  @Test func theFourthActionRuns() async {
    let rig = await rig((1...4).map { http("Step \($0)", body: "\($0)") })
    await rig.history.model.perform(actionAt: 3, of: key)
    #expect(await rig.runner.calls.map(\.body) == ["4"])
    rig.history.model.stop()
  }

  @Test func ofTwinsTheClickedOneIsSent() async {
    let rig = await rig([http(body: "first"), http(body: "second")])
    await rig.history.model.perform(actionAt: 1, of: key)
    #expect(await rig.runner.calls.map(\.body) == ["second"])
    rig.history.model.stop()
  }

  @Test func aPrivateAddressAsksFirstAndNoSendsNothing() async {
    let rig = await rig([http(url: "http://192.168.1.1/x", clear: true)], confirms: false)
    await rig.history.model.perform(actionAt: 0, of: key)
    #expect(await rig.confirmer.asked.map(\.label) == ["Restart"])
    #expect(await rig.runner.calls.isEmpty)
    #expect(rig.history.model.actionFailure == nil)
    #expect(rig.history.model.actionStates.isEmpty)
    #expect(rig.history.model.detail?.isAcknowledged == false)
    rig.history.model.stop()
  }

  @Test func theMessageOnScreenIsUsedWhenAnotherIsSelectedMeanwhile() async {
    let rig = await rig([http(body: "on screen")])
    await rig.history.add("b", actions: [http(body: "selected")])
    await rig.history.model.select(MessageKey(topic: "alerts", id: "b"))
    await rig.history.model.perform(actionAt: 0, of: key)
    #expect(await rig.runner.calls.map(\.body) == ["on screen"])
    rig.history.model.stop()
  }

  @Test func aServerErrorShowsTheFailure() async {
    let rig = await rig([http(clear: true)], failure: .invalidResponse("HTTP 500"))
    await rig.history.model.perform(actionAt: 0, of: key)
    #expect(rig.history.model.actionFailure?.contains("HTTP 500") == true)
    #expect(rig.history.model.actionStates.isEmpty)
    #expect(rig.history.model.detail?.isAcknowledged == false)
    rig.history.model.stop()
  }

  @Test(arguments: [true, false])
  func onlyClearAcknowledges(clear: Bool) async {
    let rig = await rig([http(clear: clear)])
    await rig.history.model.perform(actionAt: 0, of: key)
    #expect(rig.history.model.detail?.isAcknowledged == clear)
    rig.history.model.stop()
  }

  @Test(arguments: [true, false])
  func aLinkAcknowledgesOnlyWithClear(clear: Bool) async throws {
    let url = try #require(URL(string: "https://example.com/page"))
    let rig = await rig([MessageAction(kind: .view, label: "Open", url: url, clear: clear)])
    await rig.history.model.perform(actionAt: 0, of: key)
    #expect(await rig.opener.opened == [url])
    #expect(rig.history.model.detail?.isAcknowledged == clear)
    rig.history.model.stop()
  }

  @Test func aLinkThatDidNotOpenIsAFailure() async {
    let url = URL(string: "https://example.com/page")
    let rig = await rig([MessageAction(kind: .view, label: "Open", url: url)], opens: false)
    await rig.history.model.perform(actionAt: 0, of: key)
    #expect(rig.history.model.actionFailure != nil)
    rig.history.model.stop()
  }

  @Test func twoQuickClicksSendOnce() async {
    let gate = GatedRunner()
    let rig = await rig([http()], running: gate)
    let model = rig.history.model
    let first = Task { await model.perform(actionAt: 0, of: key) }
    #expect(await NtfyTesting.eventually { await gate.calls == 1 })
    #expect(model.actionStates[ActionID(message: key, index: 0)] == .running)
    await model.perform(actionAt: 0, of: key)
    #expect(await gate.calls == 1)
    await gate.open()
    await first.value
    model.stop()
  }
}

/// Holds every request until `open()`.
private actor GatedRunner: HTTPActionRunning {
  private(set) var calls = 0
  private var isOpen = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  func run(_ call: HTTPCall) async throws(NtfyError) {
    calls += 1
    if !isOpen { await withCheckedContinuation { waiting.append($0) } }
  }

  func open() {
    isOpen = true
    for continuation in waiting { continuation.resume() }
    waiting = []
  }
}
