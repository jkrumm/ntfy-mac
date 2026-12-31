import BasaltUITesting
import NtfyAppLogic
import Testing

/// History and Settings as VoiceOver finds them, in every state the snapshots draw.
@MainActor @Suite(.serialized)
struct HistoryAccessTests {
  nonisolated static let targets = unique(
    SnapshotPlan.specs.map(\.target).filter { $0.window == .history || $0.window == .settings })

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
