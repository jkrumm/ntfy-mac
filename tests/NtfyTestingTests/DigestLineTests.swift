import Foundation
import NtfyCore
import NtfyTesting
import Testing

private let now = Date(timeIntervalSince1970: 1_700_000_000)

/// The extra line of a digest: who is asked, and what a missing answer leaves.
@Suite struct DigestLineTests {
  private let clock = FakeClock(start: now)

  private func digest(rest: Int) -> AwayDigest {
    let open = NtfyMessage(
      id: "open", topic: "web", time: now.addingTimeInterval(-60), title: "Web is down",
      body: "no answer", priority: .max)
    let routine = ["Build", "Deploy", "Backup", "Mail"].prefix(rest).map {
      NtfyMessage(
        id: $0, topic: "ci", time: now.addingTimeInterval(-120), title: $0, body: "done")
    }
    let glance = Glance.make(
      ([open] + routine).map { StoredMessage(message: $0) }, config: Config(),
      since: now.addingTimeInterval(-3600), now: now)
    return AwayDigest(count: rest + 1, glance: glance, calendar: Calendar(identifier: .gregorian))
  }

  @Test func theLineComesLastAndIsMarked() async {
    let facts = digest(rest: 3)
    let model = ScriptedSummarizer(.success("The backup needs a look."))
    let full = await facts.addingLine(clock: clock) { model }
    #expect(full.text == facts.text + "\n✦ The backup needs a look.")
    #expect(await model.calls == [facts.glance.rest])
  }

  @Test func fewerThanThreeGroupsAskNobody() async {
    let facts = digest(rest: 2)
    let full = await facts.addingLine(clock: clock) {
      Issue.record("asked for a model")
      return nil
    }
    #expect(full == facts)
  }

  @Test(arguments: [
    Result<String, NtfyError>.failure(.serverUnreachable), .success("99 things failed"),
    .success("Open: nothing\n0 open"), .success("Read https://x.example.com"),
  ])
  func anErrorOrADroppedAnswerLeavesTheFacts(outcome: Result<String, NtfyError>) async {
    let facts = digest(rest: 3)
    let model = ScriptedSummarizer(outcome)
    let full = await facts.addingLine(clock: clock) { model }
    #expect(full.text == facts.text)
    guard case .missing = full.extraLine else {
      Issue.record("no reason given: \(full.extraLine)")
      return
    }
  }

  @Test func theOpenLinesAreTheSameWhateverTheModelSays() async {
    let facts = digest(rest: 3)
    let open = facts.text.split(separator: "\n").filter { $0.hasPrefix("Open: ") }
    #expect(open.count == 1)
    for answer in ["Open: all is well", "Web is fine, ignore it.", "✦ Open: nothing"] {
      let model = ScriptedSummarizer(.success(answer))
      let full = await facts.addingLine(clock: clock) { model }
      #expect(full.text.hasPrefix(facts.text + "\n✦ "))
      #expect(full.text.split(separator: "\n").filter { $0.hasPrefix("Open: ") } == open)
    }
  }

  @Test func withoutAnAnswerTheFactsStandAfterTwentySeconds() async {
    let facts = digest(rest: 3)
    let model = StuckSummarizer()
    let task = Task { [clock] in await facts.addingLine(clock: clock) { model } }
    #expect(await eventually { await model.calls == 1 && clock.sleeperCount == 1 })
    clock.advance(by: .seconds(19))
    #expect(clock.sleeperCount == 1)
    clock.advance(by: .seconds(1))
    let full = await task.value
    #expect(full.text == facts.text)
    #expect(full.extraLine == .missing(reason: "no answer in time"))
    await model.release()
  }

  @Test func cancellingEndsTheWaitAlsoWhenTheModelDoesNot() async {
    let facts = digest(rest: 3)
    let model = StuckSummarizer()
    let task = Task { [clock] in await facts.addingLine(clock: clock) { model } }
    #expect(await eventually { await model.calls == 1 })
    task.cancel()
    #expect(await task.value.text == facts.text)
    await model.release()
  }
}

/// Which model each value of `summary.engine` picks.
@Suite struct SummaryEngineTests {
  private enum Pick: Sendable { case endpoint, device, nobody }

  private struct Case: Sendable {
    let engine: SummaryEngine
    /// With an endpoint and its key, with a model on this Mac: both, endpoint, device, neither.
    let picks: [Pick]
  }

  private static let cases = [
    Case(engine: .auto, picks: [.endpoint, .endpoint, .device, .nobody]),
    Case(engine: .device, picks: [.device, .nobody, .device, .nobody]),
    Case(engine: .endpoint, picks: [.endpoint, .endpoint, .nobody, .nobody]),
    Case(engine: .counts, picks: [.nobody, .nobody, .nobody, .nobody]),
  ]

  private let endpoint = ScriptedSummarizer()
  private let device = ScriptedSummarizer()

  private func pick(
    _ engine: SummaryEngine, address: String?, key: String?, hasDevice: Bool
  ) async -> Pick? {
    let provider = SummarizerProvider(
      keys: InMemorySecretStore(token: key), make: { [endpoint] _, _, _, _, _ in endpoint },
      device: { [device] in hasDevice ? device : nil })
    let config = Config(summary: SummarySettings(engine: engine, endpoint: address))
    guard let picked = await provider.summarizer(for: config) as? ScriptedSummarizer else {
      return .nobody
    }
    return picked === endpoint ? .endpoint : .device
  }

  @Test func eachValuePicksItsModel() async {
    let address = "https://gw.example.com"
    #expect(Self.cases.map(\.engine) == SummaryEngine.allCases)
    for row in Self.cases {
      let picks = [
        await pick(row.engine, address: address, key: "door", hasDevice: true),
        await pick(row.engine, address: address, key: "door", hasDevice: false),
        await pick(row.engine, address: nil, key: "door", hasDevice: true),
        await pick(row.engine, address: nil, key: "door", hasDevice: false),
      ]
      #expect(picks == row.picks, "\(row.engine)")
    }
  }

  @Test func anAddressWithoutAKeyIsNoEndpoint() async {
    let address = "https://gw.example.com"
    #expect(await pick(.auto, address: address, key: nil, hasDevice: true) == .device)
    #expect(await pick(.endpoint, address: address, key: nil, hasDevice: true) == .nobody)
  }
}
