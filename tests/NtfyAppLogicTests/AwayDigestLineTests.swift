import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// The extra line in the digest the runner posts.
@Suite struct AwayDigestLineTests {
  /// Three routine groups and, unless `calm`, one that is open.
  private func away(_ rig: DigestRig, calm: Bool = false) async {
    await rig.runner.process(.screenLocked)
    rig.minutes(70)
    for title in ["Build", "Deploy", "Backup"] { await rig.arrive(title, title: title) }
    if !calm { await rig.arrive("urgent", priority: 5) }
    rig.minutes(1)
  }

  @Test func aPostedDigestEndsWithTheLine() async {
    let model = ScriptedSummarizer(.success("The backup needs a look."))
    let rig = DigestRig(model: model)
    await away(rig)
    await rig.runner.process(.screenUnlocked)
    #expect(
      await rig.poster.digests.map(\.body).last?.hasSuffix("\n✦ The backup needs a look.") == true)
    #expect(await model.calls.count == 1)
  }

  @Test func aCalmReturnAsksNobody() async {
    let model = ScriptedSummarizer()
    let rig = DigestRig(model: model)
    await away(rig, calm: true)
    await rig.runner.process(.screenUnlocked)
    #expect(await rig.runner.takeCalm()?.count == 3)
    #expect(await model.calls.isEmpty)
  }

  @Test func noAnswerPostsTheFactsAtTheLimit() async {
    let model = StuckSummarizer()
    let rig = DigestRig(model: model)
    await away(rig)
    let returning = Task { await rig.runner.process(.screenUnlocked) }
    #expect(await eventually { await model.calls == 1 && rig.clock.sleeperCount == 1 })
    #expect(await rig.poster.digests.isEmpty)
    rig.clock.advance(by: AwayDigest.lineLimit)
    await returning.value
    #expect(await rig.poster.digests.count == 1)
    #expect(await rig.poster.digests.last?.body.contains("✦") == false)
    await model.release()
  }

  @Test func aPauseSetWhileTheModelWritesHoldsTheDigest() async {
    let model = StuckSummarizer()
    let rig = DigestRig(model: model)
    await away(rig)
    let returning = Task { await rig.runner.process(.screenUnlocked) }
    #expect(await eventually { await model.calls == 1 && rig.clock.sleeperCount == 1 })
    let until = rig.clock.now().addingTimeInterval(3600)
    await rig.config.update { $0.pausedUntil = until }
    rig.clock.advance(by: AwayDigest.lineLimit)
    await returning.value
    #expect(await rig.poster.digests.isEmpty)
    #expect(await rig.record.lastDigest == nil)
    await model.release()
  }
}
