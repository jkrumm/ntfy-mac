import Testing

@testable import NtfyCore

@Suite struct QuestionTests {
  @Test func aDetailOnManyLinesIsAllowed() {
    let question = Question("Deploy?", detail: "14 commits\ntests green")
    #expect(question.problem == nil)
  }

  @Test func aQuestionWithALineBreakIsRefused() {
    let problem = Question("Deploy?\nProd or staging?").problem
    #expect(problem == "The question must be one line; put more in the detail.")
  }

  @Test func surroundingWhitespaceIsNotALineBreak() {
    #expect(Question("  Deploy?  ").problem == nil)
  }
}
