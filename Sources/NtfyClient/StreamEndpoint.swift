import Foundation
import NtfyCore

/// Builds the subscription URL for a set of topics.
public enum StreamEndpoint {
  /// `poll` turns the live subscription into a one-shot read of the cache.
  public static func url(
    base: URL, topics: [String], since: String?, poll: Bool = false, token: String? = nil,
    allowInsecure: Bool = false
  ) throws(NtfyError) -> URL {
    guard !topics.isEmpty else { throw .invalidResponse("no topics to subscribe to") }
    if let bad = topics.first(where: { !TopicResolver.isValid($0) }) {
      throw .invalidTopic(bad)
    }
    var query: [URLQueryItem] = []
    if let since { query.append(URLQueryItem(name: "since", value: since)) }
    if poll { query.append(URLQueryItem(name: "poll", value: "1")) }
    return try ServerEndpoint.url(
      base: base, path: topics.joined(separator: ",") + "/json", query: query, token: token,
      allowInsecure: allowInsecure)
  }
}
