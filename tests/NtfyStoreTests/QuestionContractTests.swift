import Foundation
import NtfyCore
import NtfyTesting
import Testing

@Suite struct QuestionContractTests {
  @Test(arguments: Backend.allCases)
  func aStoredQuestionKeepsItsOptionsAndItsEnd(_ backend: Backend) async throws {
    let rig = try HistoryRig(backend)
    let question = Question("Go?", options: ["A", "B"], timeout: 60.5)
      .message(id: "q", at: Date(timeIntervalSince1970: 1_700_000_000))
    try await rig.store.append(question)
    let stored = try #require(try await rig.store.message(topic: "local", id: "q")).message
    #expect(stored.actions == question.actions)
    #expect(stored.isQuestion)
    #expect(stored.expires == question.expires)
  }
}
