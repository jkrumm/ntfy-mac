import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

private let day: TimeInterval = 24 * 60 * 60

/// What the menu bar panel says and does, without its view.
@MainActor @Suite struct PanelModelTests {
  private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }

  private func started(_ rig: ModelRig) async {
    rig.model.start()
    #expect(await rig.eventually { rig.model.glance != nil })
  }

  private func panel(_ rig: ModelRig) throws -> PanelContent { try #require(rig.model.panel) }

  // MARK: Verdict

  @Test func theVerdictCountsWhatIsOpenThenWhatIsNew() async throws {
    let rig = ModelRig(pipeline: PipelineFixture(withServer: true))
    await started(rig)
    #expect(rig.model.verdict == "Nothing needs you")
    try await rig.pipeline.history.append(rig.pipeline.message("n", title: "Build"))
    await rig.model.loadGlance()
    #expect(rig.model.verdict == "Nothing needs you, 1 new")
    try await rig.pipeline.history.append(
      rig.pipeline.message("h", title: "Disk", priority: .high))
    await rig.model.loadGlance()
    #expect(rig.model.verdict == "1 open")
    rig.model.stop()
  }

  @Test func withoutAServerTheVerdictSaysSo() async {
    let rig = ModelRig()
    await started(rig)
    #expect(rig.model.verdict == "No server yet")
    #expect(rig.model.receptionProblem == nil)
    rig.model.stop()
  }

  @Test func aHaltedStreamIsNeverCalledCalm() async throws {
    let rig = ModelRig(pipeline: PipelineFixture(withServer: true), calendar: utc)
    await started(rig)
    await rig.pipeline.supervisor?.start()
    #expect(await rig.eventually { !rig.pipeline.stream.calls.isEmpty })
    rig.pipeline.stream.fail(.unauthorized)
    #expect(await rig.eventually { rig.model.receptionProblem != nil })
    #expect(rig.model.verdict == "Not receiving")
    // The fake clock starts at 22:13:20 UTC.
    #expect(
      rig.model.receptionProblem?.text
        == "Not receiving since 22:13. Access refused: check sign-in and topics.")
    #expect(rig.model.receptionProblem?.remedy == .settings)
    await rig.pipeline.supervisor?.stop()
    rig.model.stop()
  }

  @Test func aLostConnectionShowsAfterTwoMinutesWithTheTimeItWasLost() async {
    let rig = ModelRig(pipeline: PipelineFixture(withServer: true), calendar: utc)
    await started(rig)
    await rig.pipeline.supervisor?.start()
    #expect(await rig.eventually { !rig.pipeline.stream.calls.isEmpty })
    rig.pipeline.stream.fail(.serverUnreachable)
    #expect(await rig.eventually { rig.model.connection.canReconnect })
    #expect(rig.model.receptionProblem == nil)
    rig.pipeline.clock.advance(by: .seconds(121))
    #expect(await rig.eventually { rig.model.receptionProblem != nil })
    #expect(
      rig.model.receptionProblem?.text
        == "Not receiving since 22:13. The server does not answer.")
    #expect(rig.model.receptionProblem?.remedy == .reconnect)
    await rig.pipeline.supervisor?.stop()
    rig.model.stop()
  }

  @Test func aHistoryThatCannotBeOpenedHasNoRemedy() async {
    let rig = ModelRig()
    rig.source.fail(.storage("disk full"))
    rig.model.start()
    #expect(await rig.eventually { rig.model.receptionProblem != nil })
    #expect(rig.model.receptionProblem?.remedy == nil)
    #expect(rig.model.verdict == "Not receiving")
    rig.model.stop()
  }

  // MARK: Status line

  @Test func theStatusLineSaysUntilWhenNotificationsAreHeld() async {
    let rig = ModelRig(pipeline: PipelineFixture(withServer: true), calendar: utc)
    await started(rig)
    let now = rig.pipeline.clock.now()
    #expect(!rig.model.isHolding)
    await rig.model.pause(.duration(3600))
    #expect(rig.model.statusLine(now: now) == "Paused until 23:13")
    await rig.model.pause(.indefinitely)
    #expect(rig.model.statusLine(now: now) == "Paused until you resume")
    await rig.model.setPresenting(true)
    #expect(rig.model.canEndHold)
    await rig.model.endHold()
    #expect(rig.model.statusLine(now: now) == "Presenting until 23:13")
    await rig.model.endHold()
    #expect(!rig.model.canEndHold && !rig.model.isHolding)
    rig.model.stop()
  }

  @Test func theStatusLineNamesTheAgeOfTheLastMessage() async throws {
    let rig = ModelRig(pipeline: PipelineFixture(withServer: true))
    try await rig.pipeline.history.append(rig.pipeline.message("a", age: 4 * 60))
    await started(rig)
    #expect(await rig.eventually { rig.model.recent.count == 1 })
    let now = rig.pipeline.clock.now()
    #expect(rig.model.statusLine(now: now) == "Connecting, last message 4 min ago")
    let sent = now.addingTimeInterval(-4 * 60)
    #expect(rig.model.statusLine(now: sent) == "Connecting, last message just now")
    rig.model.stop()
  }

  // MARK: Rows

  @Test func openingKeepsTheNewRowsListed() async throws {
    let rig = ModelRig()
    try await rig.pipeline.history.append(rig.pipeline.message("a", age: 60, title: "Build"))
    await started(rig)
    await rig.model.menuOpened()
    #expect(try panel(rig).fresh.map(\.title) == ["Build"])
    #expect(try panel(rig).fresh.map(\.mark) == [.none])
    rig.model.stop()
  }

  @Test func readingARowKeepsAnOpenOneAndDropsANewOne() async throws {
    let rig = ModelRig()
    try await rig.pipeline.history.append(rig.pipeline.message("n1", age: 9, title: "Build"))
    try await rig.pipeline.history.append(rig.pipeline.message("n2", age: 8, title: "Build"))
    try await rig.pipeline.history.append(
      rig.pipeline.message("h", age: 7, title: "Disk", priority: .high))
    await started(rig)
    for row in try panel(rig).rows { await rig.model.markRead(row.group) }
    #expect(try panel(rig).rows.map(\.title) == ["Disk"])
    #expect(await rig.pipeline.history.count(HistoryQuery(unreadOnly: true)) == 0)
    rig.model.stop()
  }

  @Test func sixRowsAreListedAndTheRestIsCounted() async throws {
    let rig = ModelRig()
    let history = rig.pipeline.history
    for name in ["a", "b", "c", "d", "e"] {
      try await history.append(
        rig.pipeline.message(name, age: 60, title: "Alert \(name)", priority: .high))
    }
    for name in ["f", "g", "h"] {
      try await history.append(
        rig.pipeline.message(name, topic: "ci", age: 90, title: "Build \(name)"))
    }
    try await history.append(
      rig.pipeline.message("l", topic: "home", age: 90, title: "Door", priority: .low))
    try await history.append(
      rig.pipeline.message("old", age: 2 * day, title: "Old", priority: .high))
    try await history.append(
      rig.pipeline.message("down", age: 41 * 60, title: "shop Down [Uptime-Kuma]", priority: .high))
    try await history.append(rig.pipeline.message("up", title: "shop Up [Uptime-Kuma]"))
    await started(rig)
    let content = try panel(rig)
    #expect(content.open.count == 5)
    #expect(content.fresh.count == 1)
    #expect(
      content.lines.map(\.text) == [
        "1 older, still open", "1 recovered, after 41 min", "ci\u{A0}2 · home\u{A0}1",
      ])

    for name in ["i", "j"] {
      try await history.append(
        rig.pipeline.message(name, title: "Alert \(name)", priority: .high))
    }
    await rig.model.loadGlance()
    #expect(try panel(rig).rows.count == PanelContent.rowLimit)
    #expect(try panel(rig).lines.first?.text == "1 more open")
    rig.model.stop()
  }

  @Test func aRowSaysWhatHappenedHowOftenAndWhere() async throws {
    let rig = ModelRig()
    let history = rig.pipeline.history
    try await history.append(
      rig.pipeline.message("d1", age: 90, title: "nas Down [Uptime-Kuma]", priority: .high))
    try await history.append(
      rig.pipeline.message("d2", age: 60, title: "nas Down [Uptime-Kuma]", priority: .high))
    try await history.append(rig.pipeline.message("x", topic: "garden", age: 30))
    await started(rig)
    let rows = try panel(rig).rows
    #expect(rows.map(\.title) == ["nas is down", "body x"])
    #expect(rows.map(\.detail) == ["alerts · 2 times · body d2", "garden"])
    #expect(rows.map(\.mark) == [.alarm, .none])
    #expect(rows.first?.newest == MessageKey(topic: "alerts", id: "d2"))
    rig.model.stop()
  }

  @Test func aLongTopicLeavesRoomForTheText() async throws {
    let rig = ModelRig()
    let topic = "kubernetes-production-deployments-eu-west"
    try await rig.pipeline.history.append(
      rig.pipeline.message("k", topic: topic, title: "Rollout"))
    await started(rig)
    #expect(try panel(rig).fresh.first?.detail == "kubernetes-pr…ts-eu-west · body k")
    rig.model.stop()
  }

  // MARK: Done and Clear

  @Test func doneOnAGroupOfThreeEmptiesIt() async throws {
    let rig = ModelRig()
    for (index, id) in ["d1", "d2", "d3"].enumerated() {
      try await rig.pipeline.history.append(
        rig.pipeline.message(id, age: Double(9 - index), title: "Disk", priority: .high))
    }
    await started(rig)
    let row = try #require(try panel(rig).open.first)
    #expect(row.group.count == 3)
    await rig.model.done(row.group)
    #expect(try panel(rig).rows.isEmpty)
    #expect(await rig.pipeline.history.unacknowledged(minPriority: .min).isEmpty)
    rig.model.stop()
  }

  @Test func clearEmptiesTheOlderOnesAndSparesAMessageStoredLater() async throws {
    let rig = ModelRig()
    let history = rig.pipeline.history
    try await history.append(
      rig.pipeline.message("old", age: 3 * day, title: "Old", priority: .high))
    try await history.append(
      rig.pipeline.message("h1", age: 60, title: "Disk", priority: .high))
    try await history.append(rig.pipeline.message("n", age: 50, title: "Build"))
    await started(rig)
    #expect(try panel(rig).canClear(at: rig.pipeline.clock.now()))
    // The same text as an open row, but stored after the panel was read.
    try await history.append(rig.pipeline.message("h2", title: "Disk", priority: .high))
    await rig.model.clear()
    #expect(await history.unacknowledged(minPriority: .min).map(\.message.id) == ["h2"])
    #expect(rig.model.glance?.older.isEmpty == true)
    #expect(try panel(rig).open.map(\.newest?.id) == ["h2"])
    #expect(try panel(rig).fresh.isEmpty)
    rig.model.stop()
  }

  @Test func aCalmPanelHasNothingToClear() async throws {
    let rig = ModelRig()
    try await rig.pipeline.history.append(
      rig.pipeline.message("l", age: 60, title: "Door", priority: .low))
    await started(rig)
    #expect(try !panel(rig).canClear(at: rig.pipeline.clock.now()))
    #expect(try panel(rig).lines.map(\.text) == ["alerts\u{A0}1"])
    rig.model.stop()
  }

  // MARK: Gap

  @Test func aGapSinceTheLastLookShowsUntilItIsClosedOrSeen() async {
    let pipeline = PipelineFixture()
    let now = pipeline.clock.now()
    let gap = HealthGap(
      from: now.addingTimeInterval(-4 * 3600), to: now.addingTimeInterval(-3600), caughtUp: 12)
    let looks = ManualLooks(
      last: now.addingTimeInterval(-5 * 3600), gap: gap, clock: pipeline.clock)
    let rig = ModelRig(pipeline: pipeline, looks: looks)
    await started(rig)
    await rig.model.menuOpened()
    #expect(rig.model.gapNotice == "Off for 3 hours. 12 messages caught up.")
    rig.model.dismissGapNotice()
    #expect(rig.model.gapNotice == nil)
    rig.model.stop()

    let next = ModelRig(pipeline: pipeline, looks: looks)
    await started(next)
    await next.model.menuOpened()
    #expect(next.model.gapNotice == nil)
    next.model.stop()
  }
}

extension PanelModelTests {
  @Test func readAllTakesTheNewOnesAndLeavesTheOpenOnes() async throws {
    let rig = ModelRig()
    let history = rig.pipeline.history
    try await history.append(rig.pipeline.message("h", age: 60, title: "Disk", priority: .high))
    try await history.append(rig.pipeline.message("n", age: 50, title: "Build"))
    await started(rig)
    #expect(rig.model.canReadAll)
    await rig.model.readAll()
    #expect(!rig.model.canReadAll)
    #expect(try panel(rig).open.map(\.newest?.id) == ["h"])
    #expect(try panel(rig).fresh.isEmpty)
    #expect(await history.unacknowledged(minPriority: .min).map(\.message.id) == ["h", "n"])
    rig.model.stop()
  }

  @Test func readAllOverAnUnreadableConfigMarksNothing() async throws {
    let rig = ModelRig()
    let history = rig.pipeline.history
    try await history.append(rig.pipeline.message("n", age: 50, title: "Build"))
    await started(rig)
    await rig.pipeline.config.breakFile()
    await rig.model.readAll()
    #expect(try await history.message(topic: "alerts", id: "n")?.isRead == false)
    rig.model.stop()
  }

  @Test func clearLeavesAQuestionThatStillWaitsAndTakesAnExpiredOne() async throws {
    let rig = ModelRig()
    let history = rig.pipeline.history
    let now = rig.pipeline.clock.now()
    let waiting = Question("Deploy?", timeout: 600).message(id: "waiting", at: now)
    let expired = Question("Merge?", timeout: 60).message(id: "expired", at: now - 120)
    try await history.append(waiting)
    try await history.append(expired)
    try await history.append(rig.pipeline.message("h", title: "Disk", priority: .high))
    await started(rig)
    #expect(try panel(rig).canClear(at: now))
    await rig.model.clear()
    #expect(await history.unacknowledged(minPriority: .min).map(\.message.id) == ["waiting"])
    #expect(try panel(rig).rows.map(\.newest?.id) == ["waiting"])
    #expect(try !panel(rig).canClear(at: now))
    // Nobody waits any more, so Clear takes it.
    #expect(try panel(rig).canClear(at: now + 601))
    let row = try #require(try panel(rig).open.first)
    await rig.model.done(row.group)
    #expect(try panel(rig).rows.isEmpty)
    rig.model.stop()
  }
}
