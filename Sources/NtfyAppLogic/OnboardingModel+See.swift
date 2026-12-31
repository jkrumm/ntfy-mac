import Foundation
import NtfyCore

/// The second step: one message sent on a click, and whether it came back into the history.
extension OnboardingModel {
  // MARK: See a message arrive

  /// What publishes to the chosen topic from a terminal. The token is never part of it.
  public var curlCommand: String? {
    guard let server, let selectedTopic else { return nil }
    let authorization = isPublic ? "" : "-H 'Authorization: Bearer <your token>' "
    let address = server.appending(path: selectedTopic).absoluteString
    return "curl \(authorization)-d 'Hello from curl' \(address)"
  }

  /// Adds a topic to the ones read, for a server that has none yet.
  public func subscribeTopic() async {
    guard let name = TopicResolver.typedName(newTopicText) else {
      topicError = "A topic name has letters, digits, - and _, at most 64."
      return
    }
    do throws(NtfyError) {
      try await dependencies.config.update { $0.addExtraTopic(name) }
    } catch {
      topicError = "The topic could not be saved: \(error)."
      return
    }
    topicError = nil
    newTopicText = ""
    if !topics.contains(name) { topics.append(name) }
    selectedTopic = name
  }

  public var canSend: Bool {
    connection == .connected && selectedTopic != nil && arrival != .sending
  }

  /// The line under the Send button, nil before the first click.
  public var arrivalText: String? {
    switch arrival {
    case .idle: nil
    case .sending: "Sending\u{2026}"
    case .waiting: "Sent. Waiting for it to arrive."
    case .arrived: "Arrived"
    case .nothingYet: "Nothing yet. \(connection.title)"
    case .refused: "This topic does not allow sending."
    case .failed(let reason): reason
    }
  }

  /// Publishes the test message once.
  public func send() async {
    guard canSend, let topic = selectedTopic else { return }
    forgetSent()
    let current = attempt
    arrival = .sending
    startPatience()
    do throws(NtfyError) {
      let publishing: any NtfyPublishing
      switch try await dependencies.publisher.resolve() {
      case .ready(let ready): publishing = ready
      case .notConfigured: return fail(.failed(ComposerErrorText.notConfigured), attempt: current)
      case .invalid(let reason): return fail(.failed(reason), attempt: current)
      }
      let published = try await publishing.publish(
        PublishRequest(topic: topic, message: Self.testMessage))
      guard current == attempt else { return }
      sent = published
      if arrival == .sending { arrival = .waiting }
      await checkArrival()
    } catch {
      let refused = error == .unauthorized
      fail(refused ? .refused : .failed(ComposerErrorText.describe(error)), attempt: current)
    }
  }

  private func fail(_ failure: WelcomeArrival, attempt current: Int) {
    guard current == attempt else { return }
    patienceTask?.cancel()
    arrival = failure
  }

  func forgetSent() {
    attempt += 1
    sent = nil
    patienceTask?.cancel()
    patienceTask = nil
    arrival = .idle
  }

  private func startPatience() {
    let clock = dependencies.clock
    patienceTask = Task {
      do { try await clock.sleep(for: Self.patience) } catch { return }
      if arrival == .sending || arrival == .waiting { arrival = .nothingYet }
    }
  }

  /// Arrived means the history holds the id the server gave the message.
  private func checkArrival() async {
    guard let sent, arrival != .arrived, let inbox = handles?.inbox else { return }
    let current = attempt
    do throws(NtfyError) {
      guard try await inbox.message(topic: sent.topic, id: sent.id) != nil,
        current == attempt
      else { return }
    } catch {
      // Not read is not "not there": the next history write asks again.
      return
    }
    patienceTask?.cancel()
    arrival = .arrived
  }

  // MARK: Pipeline

  /// Follows the connection and the history while the window is open. Idempotent.
  public func follow() {
    guard following == nil else { return }
    let rebuilds = dependencies.source.rebuilds()
    following = Task {
      await attach()
      for await _ in rebuilds { await attach() }
    }
  }

  public func stop() {
    following?.cancel()
    following = nil
    detach()
    patienceTask?.cancel()
  }

  private func detach() {
    for task in pipelineTasks { task.cancel() }
    pipelineTasks = []
    handles = nil
  }

  private func attach() async {
    let next = await dependencies.source.current()
    guard !Task.isCancelled else { return }
    detach()
    handles = next
    guard let next else {
      connection = .connecting
      return
    }
    if let supervisor = next.supervisor {
      pipelineTasks.append(
        Task {
          for await status in supervisor.status where !Task.isCancelled {
            connection = ConnectionSummary(status)
          }
        })
    } else {
      connection = .notConfigured
    }
    let signals = next.changes.changes()
    pipelineTasks.append(
      Task {
        for await _ in signals { await checkArrival() }
      })
    await checkArrival()
  }
}
