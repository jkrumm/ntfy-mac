import NtfyCore

/// A summarizer that answers with a fixed text, or fails, and remembers what it was asked.
public actor ScriptedSummarizer: MessageSummarizing {
  public private(set) var calls: [[MessageGroup]] = []
  private var outcome: Result<String, NtfyError>

  public init(_ outcome: Result<String, NtfyError> = .success("summary")) {
    self.outcome = outcome
  }

  public func setOutcome(_ outcome: Result<String, NtfyError>) {
    self.outcome = outcome
  }

  public func line(_ rest: [MessageGroup]) throws(NtfyError) -> String {
    calls.append(rest)
    return try outcome.get()
  }
}

/// A summarizer that never answers and does not react to being cancelled, as a stuck model.
/// `release` ends the calls that wait.
public actor StuckSummarizer: MessageSummarizing {
  public private(set) var calls = 0
  private var waiting: [CheckedContinuation<Void, Never>] = []

  public init() {}

  public func line(_ rest: [MessageGroup]) async throws(NtfyError) -> String {
    calls += 1
    await withCheckedContinuation { waiting.append($0) }
    return "too late"
  }

  public func release() {
    for continuation in waiting { continuation.resume() }
    waiting = []
  }
}
