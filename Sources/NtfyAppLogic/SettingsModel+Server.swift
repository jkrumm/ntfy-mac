import Foundation
import NtfyCore

extension SettingsModel {
  func publicURL(of config: Config) -> String {
    config.anonymous ? config.url ?? Self.publicServer : Self.publicServer
  }

  // MARK: Server

  public func setAllowInsecure(_ allow: Bool) async {
    await write { $0.allowInsecure = allow }
  }

  /// Tests what the chosen sign-in shows; saves it only if the server accepts it.
  public func testAndSave() async {
    guard !serverTest.isTesting else { return }
    guard signIn == .token else { return await savePublic(removeToken: false) }
    serverTest = .testing
    let state = await connection.testAndSave(urlText: urlText, tokenText: tokenText)
    serverTest = state
    let topics: [String]
    switch state {
    case .finished(.ok(let found)), .savedWithout(let found, _): topics = found
    default: return
    }
    tokenText = ""
    serverTopics = topics
    await reloadConfig()
    urlText = config.url ?? urlText
  }

  /// The yes to "This removes your token."
  public func confirmTokenRemoval() async {
    guard !serverTest.isTesting else { return }
    await savePublic(removeToken: true)
  }

  private func savePublic(removeToken: Bool) async {
    serverTest = .testing
    let outcome = await connection.testAndSavePublic(
      urlText: publicURLText, topicText: publicTopicText, removeToken: removeToken)
    switch outcome {
    case .needsTokenRemoval:
      serverTest = .idle
      confirmsTokenRemoval = true
    case .finished(let result):
      serverTest = .finished(result)
    case .saved(let topics, let dropped):
      publicTopicText = ""
      tokenText = ""
      serverTopics = []
      await reloadConfig()
      publicURLText = publicURL(of: config)
      serverTest = .savedPublic(topics: topics, dropped: dropped)
    }
  }
}
