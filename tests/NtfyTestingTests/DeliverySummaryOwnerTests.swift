import Foundation
import NtfyCore
import NtfyTesting
import Testing

private actor Owner: MissedSummaryOwner {
  private let answer: Bool
  private(set) var asked = 0

  init(_ answer: Bool) { self.answer = answer }

  func claims() -> Bool {
    asked += 1
    return answer
  }
}

@Suite struct DeliverySummaryOwnerTests {
  private static let ids = ["a", "b", "c"]

  /// Three messages hours old, which a catch-up announces as one summary.
  private func announce(claimed: Bool) async throws -> (DeliveryRig, Owner) {
    let rig = DeliveryRig()
    let owner = Owner(claimed)
    await rig.service.setSummaryOwner(owner)
    let messages = Self.ids.map { rig.message($0, age: 2 * 60 * 60) }
    for message in messages { try await rig.history.append(message) }
    await rig.service.announceMissed(messages)
    await rig.settle()
    return (rig, owner)
  }

  private func unnotified(_ rig: DeliveryRig) async throws -> Int {
    var count = 0
    for id in Self.ids {
      let stored = try await rig.history.message(topic: "t", id: id)
      if stored?.notifiedAt == nil { count += 1 }
    }
    return count
  }

  @Test func anUnclaimedBatchPostsItsSummary() async throws {
    let (rig, owner) = try await announce(claimed: false)
    #expect(await rig.eventually { await rig.poster.summaries.map(\.count) == [3] })
    #expect(await owner.asked == 1)
    await rig.service.shutdown()
  }

  @Test func aClaimedBatchIsMarkedNotifiedAndPostsNothing() async throws {
    let (rig, _) = try await announce(claimed: true)
    #expect(await rig.poster.summaries.isEmpty)
    #expect(await rig.poster.posted.isEmpty)
    #expect(try await unnotified(rig) == 0)
    await rig.service.shutdown()
  }
}
