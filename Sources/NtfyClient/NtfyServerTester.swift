import Foundation
import NtfyCore

/// `ServerTesting` over `GET /v1/account` with a token and one poll per topic without, with the
/// same URL, token and redirect rules as the stream.
public struct NtfyServerTester: ServerTesting {
  private let timeout: TimeInterval
  private let session: URLSession

  public init(
    timeout: TimeInterval = 15, session: URLSession = URLSession(configuration: .ephemeral)
  ) {
    self.timeout = timeout
    self.session = session
  }

  public func test(url: String, token: String, allowInsecure: Bool) async -> ServerTestResult {
    let base: URL
    do {
      base = try ServerAddress.parse(url)
    } catch {
      return .invalid(reason: error.description)
    }
    let client = NtfyAccountClient(
      base: base, token: token, allowInsecure: allowInsecure, timeout: timeout, session: session)
    do {
      return .ok(topics: try await client.subscribedTopics())
    } catch {
      return Self.result(for: error)
    }
  }

  public func testPublic(url: String, topics: [String]) async -> ServerTestResult {
    let base: URL
    do {
      base = try ServerAddress.parse(url)
    } catch {
      return .invalid(reason: error.description)
    }
    let usable = TopicResolver.resolve(
      selection: TopicSelection(override: topics), discovered: []
    ).topics
    guard !usable.isEmpty else { return .invalid(reason: "There is no topic to read.") }
    let poller = NtfyPoller(base: base, token: nil, timeout: timeout, session: session)
    // One by one, so a refusal names its topic. `none` checks access without loading the cache.
    for topic in usable {
      do {
        _ = try await poller.poll(topics: [topic], since: "none")
      } catch .unauthorized {
        return .needsSignIn(topic: topic)
      } catch {
        return Self.result(for: error)
      }
    }
    return .ok(topics: usable)
  }

  static func result(for error: NtfyError) -> ServerTestResult {
    switch error {
    case .unauthorized: .unauthorized
    case .serverUnreachable: .unreachable
    case .insecureServer: .insecure
    case .redirected: .redirected
    case .rateLimited: .rateLimited
    case .invalidResponse(let detail):
      .invalid(reason: "This does not look like an ntfy server (\(detail)).")
    case .invalidTopic, .noTopics, .appUnavailable, .appTimedOut, .permissionDenied, .storage:
      .invalid(reason: "The test failed: \(error).")
    }
  }
}
