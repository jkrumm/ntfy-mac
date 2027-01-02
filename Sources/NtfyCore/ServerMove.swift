import Foundation

extension Config {
  /// The local topics that do not follow to `url` by themselves: a topic name works like a
  /// password, so one added for a server stays with it. All of them when the saved address is
  /// another server (`ServerOrigin.covers`, as for the token); none when no address is saved.
  public func topicsLeftBehind(by url: URL) -> [String] {
    guard let saved = self.url else { return [] }
    if let old = try? ServerAddress.parse(saved), ServerOrigin.covers(old, url) { return [] }
    return extraTopics
  }

  /// The topics to name as left behind after a move that also adds `added`.
  public func topicsDropped(
    by url: URL, keepingTopics: Bool, adding added: [String]
  ) -> [String] {
    keepingTopics ? [] : topicsLeftBehind(by: url).filter { !added.contains($0) }
  }

  public mutating func addTopics(_ added: [String]) {
    extraTopics = extraTopics.addingTopics(added)
  }

  /// Saves `url` as the server, without the topics of another one unless `keepingTopics`.
  public mutating func move(to url: URL, keepingTopics: Bool = false) {
    if !keepingTopics {
      let left = Set(topicsLeftBehind(by: url))
      extraTopics.removeAll { left.contains($0) }
    }
    self.url = url.absoluteString
  }
}

extension [String] {
  /// These topic names, then those of `added` that are not among them yet.
  public func addingTopics(_ added: [String]) -> [String] {
    added.reduce(into: self) { if !$0.contains($1) { $0.append($1) } }
  }
}
