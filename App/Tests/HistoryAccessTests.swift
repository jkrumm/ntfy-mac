import BasaltUITesting
import Foundation
import NtfyAppLogic
import Testing

/// History and Settings as VoiceOver finds them, in every state the snapshots draw.
@MainActor @Suite(.serialized, .ownProcess)
struct HistoryAccessTests {
  nonisolated static let targets = shard(
    unique(
      SnapshotPlan.specs.map(\.target).filter { $0.window == .history || $0.window == .settings }))

  /// `make view-tests` runs this suite in several processes and gives each its share of the states as
  /// "1/2". Without the variable a process walks all of them.
  private nonisolated static func shard(_ all: [SnapshotSpec.Target]) -> [SnapshotSpec.Target] {
    guard let value = ProcessInfo.processInfo.environment["VIEW_TESTS_SHARD"] else { return all }
    guard let share = SnapshotShard(value) else { preconditionFailure("no share: \(value)") }
    return share.share(of: all)
  }

  private nonisolated static func unique(_ all: [SnapshotSpec.Target]) -> [SnapshotSpec.Target] {
    all.enumerated().filter { all.firstIndex(of: $0.element) == $0.offset }.map(\.element)
  }

  /// These draw a sidebar and a sentence, and nothing to act on: the walk has to say so.
  nonisolated static let bare: [SnapshotSpec.Target] = [
    .history(.all), .history(.nothingOpen), .history(.empty), .history(.unavailable),
  ]

  @Test(.timeLimit(.minutes(1)), arguments: targets)
  func everyControlHasAName(_ target: SnapshotSpec.Target) async throws {
    try await WindowHost.run(target) { host in
      guard !Self.bare.contains(target) else {
        #expect(throws: (any Error).self) { try host.hosted.findingsWithoutSystemParts() }
        return
      }
      let findings = try host.hosted.findingsWithoutSystemParts()
      #expect(findings.filter { $0.problem == .unnamed } == [])
    }
  }
}
