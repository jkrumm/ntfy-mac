import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

/// What Shortcuts, Spotlight and a launcher call: the four actions behind the App Intents.
@MainActor @Suite struct IntentActionsTests {
  private func actions(
    _ rig: ModelRig, publisher: (any PublisherProviding)? = nil
  ) -> IntentActions {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return IntentActions(
      model: rig.model,
      publisher: publisher ?? StubPublisherProvider(resolution: .notConfigured),
      clock: rig.pipeline.clock, calendar: calendar)
  }

  private func started(_ pipeline: PipelineFixture = PipelineFixture()) async -> ModelRig {
    let rig = ModelRig(pipeline: pipeline)
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })
    return rig
  }

  private func waiting(_ rig: ModelRig) async -> [String] {
    await rig.pipeline.history.unacknowledged(minPriority: .min).map(\.message.id).sorted()
  }

  private func add(
    _ rig: ModelRig, _ id: String, topic: String = "alerts", priority: Priority = .high
  ) async {
    _ = try? await rig.pipeline.history.append(
      rig.pipeline.message(id, topic: topic, age: 60, priority: priority))
  }

  /// The message of the error the action ends in, nil when it succeeds.
  private func failure(_ action: () async throws -> String) async -> String? {
    do {
      _ = try await action()
      return nil
    } catch let error as IntentError {
      return error.message
    } catch {
      return "another error: \(error)"
    }
  }

  @Test func pauseStoresTheEndAndSaysWhenItIs() async throws {
    let rig = await started()
    let sentence = try await actions(rig).pause(.duration(3600))
    let end = rig.pipeline.clock.now().addingTimeInterval(3600)
    #expect(await rig.pipeline.config.load().pausedUntil == end)
    #expect(rig.model.pausedUntil == end)
    // The fake clock starts at 2023-11-14 22:13:20 UTC.
    #expect(sentence == "Alerts are paused until 23:13.")
    let open = try await actions(rig).pause(.indefinitely)
    #expect(open == "Alerts are paused until you resume.")
    #expect(await rig.pipeline.config.load().pausedUntil == PauseWindow.indefinite)
    rig.model.stop()
  }

  @Test func pauseNeedsNoRunningPipeline() async throws {
    let rig = ModelRig()
    _ = try await actions(rig).pause(.duration(1800))
    #expect(await rig.pipeline.config.load().pausedUntil != nil)
  }

  @Test func resumeEndsThePause() async throws {
    let rig = await started(PipelineFixture(config: Config(pausedUntil: PauseWindow.indefinite)))
    let sentence = try await actions(rig).resume()
    #expect(sentence == "The pause has ended.")
    #expect(await rig.pipeline.config.load().pausedUntil == nil)
    #expect(rig.model.pausedUntil == nil)
    rig.model.stop()
  }

  @Test func clearAcknowledgesWhatThePanelWouldAndReportsZeroTheSecondTime() async throws {
    let rig = await started()
    await add(rig, "a")
    await add(rig, "b", topic: "home")
    let actions = actions(rig)
    #expect(try await actions.clear(topic: nil) == "Cleared 2 messages.")
    #expect(await waiting(rig).isEmpty)
    #expect(try await actions.clear(topic: nil) == "Cleared 0 messages.")
    rig.model.stop()
  }

  @Test func clearWithATopicLeavesTheOthers() async throws {
    var config = Config()
    config.updateTopic("home") { $0.hideFromAll = true }
    let rig = await started(PipelineFixture(config: config))
    await add(rig, "a")
    await add(rig, "b", topic: "home")
    // A topic hidden from All messages is left alone, unless it is the one named.
    #expect(try await actions(rig).clear(topic: nil) == "Cleared 1 message.")
    #expect(await waiting(rig) == ["b"])
    #expect(try await actions(rig).clear(topic: " home ") == "Cleared 1 message.")
    #expect(await waiting(rig).isEmpty)
    await add(rig, "c")
    #expect(try await actions(rig).clear(topic: "ci") == "Cleared 0 messages.")
    #expect(await waiting(rig) == ["c"])
    rig.model.stop()
  }

  @Test func clearAndResumeWaitForThePipeline() async throws {
    let rig = ModelRig()
    await add(rig, "a")
    let actions = actions(rig)
    let task = Task { try await actions.clear(topic: nil) }
    #expect(await rig.eventually { rig.pipeline.clock.sleeperCount > 0 })
    rig.model.start()
    #expect(await rig.eventually { rig.model.connection == .notConfigured })
    rig.pipeline.clock.advance(by: .milliseconds(100))
    #expect(try await task.value == "Cleared 1 message.")
    rig.model.stop()
  }

  @Test func notReadyInTimeIsAnErrorAndChangesNothing() async {
    let rig = ModelRig(
      pipeline: PipelineFixture(config: Config(pausedUntil: PauseWindow.indefinite)))
    await add(rig, "a")
    let actions = actions(rig)
    for action in [{ try await actions.clear(topic: nil) }, { try await actions.resume() }] {
      let task = Task { await failure(action) }
      // One sleep per step of the three seconds; each is a signal to move the clock.
      for _ in 0..<30 {
        #expect(await rig.eventually { rig.pipeline.clock.sleeperCount > 0 })
        rig.pipeline.clock.advance(by: .milliseconds(100))
      }
      let message = await task.value
      #expect(message == "ntfy-mac is not ready yet. Try again in a moment.")
    }
    #expect(await rig.pipeline.config.load().pausedUntil == PauseWindow.indefinite)
    #expect(await rig.pipeline.config.writeCount == 0)
    #expect(await waiting(rig) == ["a"])
  }

  @Test func aFailingStoreReachesTheCaller() async {
    let rig = await started()
    await add(rig, "a")
    await rig.pipeline.history.setAcknowledgeFailure(.storage("disk full"))
    let actions = actions(rig)
    #expect(await failure { try await actions.clear(topic: nil) } == "Not cleared: disk full")
    await rig.pipeline.history.setReadFailure(.storage("database is locked"))
    #expect(
      await failure { try await actions.clear(topic: nil) } == "Not cleared: database is locked")
    #expect(await waiting(rig) == ["a"])
    rig.model.stop()
  }

  @Test func sendPublishesTopicTextAndPriority() async throws {
    let rig = await started()
    let publisher = RecordingPublisher(history: rig.pipeline.history, clock: rig.pipeline.clock)
    let actions = actions(
      rig, publisher: StubPublisherProvider(resolution: .ready(publisher)))
    let sentence = try await actions.send(topic: " ci ", text: "done", priority: .high)
    #expect(sentence == "Sent to ci.")
    _ = try await actions.send(topic: "ci", text: "again", priority: .default)
    #expect(
      await publisher.requests == [
        PublishRequest(topic: "ci", message: "done", priority: .high),
        PublishRequest(topic: "ci", message: "again"),
      ])
    rig.model.stop()
  }

  @Test func sendSaysWhyItCannot() async {
    let rig = ModelRig()
    func send(_ provider: any PublisherProviding, text: String = "hi") async -> String? {
      let actions = actions(rig, publisher: provider)
      return await failure {
        try await actions.send(topic: "ci", text: text, priority: .default)
      }
    }
    let none = StubPublisherProvider(resolution: .notConfigured)
    #expect(await send(none) == ComposerErrorText.notConfigured)
    #expect(await send(none, text: " \n") == "The message is empty.")
    #expect(await send(StubPublisherProvider(resolution: .invalid("Bad URL."))) == "Bad URL.")
    #expect(
      await send(FailingPublisherProvider(error: .serverUnreachable))
        == "The server could not be reached. The message was not sent.")
  }
}
