import NtfyCore

/// Answers every connection test with a fixed result and remembers what it was asked.
public actor ScriptedServerTester: ServerTesting {
  public struct Call: Sendable, Hashable {
    public let url: String
    public let token: String
    public let allowInsecure: Bool

    public init(url: String, token: String, allowInsecure: Bool) {
      self.url = url
      self.token = token
      self.allowInsecure = allowInsecure
    }
  }

  public struct PublicCall: Sendable, Hashable {
    public let url: String
    public let topics: [String]

    public init(url: String, topics: [String]) {
      self.url = url
      self.topics = topics
    }
  }

  public private(set) var calls: [Call] = []
  /// The tests without a token.
  public private(set) var publicCalls: [PublicCall] = []
  private let result: ServerTestResult

  public init(_ result: ServerTestResult = .ok(topics: [])) {
    self.result = result
  }

  public func test(url: String, token: String, allowInsecure: Bool) -> ServerTestResult {
    calls.append(Call(url: url, token: token, allowInsecure: allowInsecure))
    return result
  }

  public func testPublic(url: String, topics: [String]) -> ServerTestResult {
    publicCalls.append(PublicCall(url: url, topics: topics))
    return result
  }
}
