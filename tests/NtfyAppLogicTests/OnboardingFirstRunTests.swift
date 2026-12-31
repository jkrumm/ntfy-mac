import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

@MainActor
private struct WelcomeRig {
  let pipeline = PipelineFixture(withServer: true)
  let source = ManualPipelineSource()
  let secrets = InMemorySecretStore()
  let tester: ScriptedServerTester
  let loginItem: InMemoryLoginItem
  let permissions = InMemoryNotificationPermission()
  let publisher: RecordingPublisher
  let model: OnboardingModel

  var config: InMemoryConfigStore { pipeline.config }
  var clock: FakeClock { pipeline.clock }

  init(
    test: ServerTestResult = .ok(topics: ["alerts", "ops"]),
    loginItem: InMemoryLoginItem = InMemoryLoginItem()
  ) {
    tester = ScriptedServerTester(test)
    self.loginItem = loginItem
    publisher = RecordingPublisher(history: pipeline.history, clock: pipeline.clock)
    source.set(pipeline.handles)
    let flow = NotificationPermissionFlow(
      permissions: permissions, opener: RecordingOpener(), quitGuard: RecordingQuitGuard(),
      source: source, clock: pipeline.clock)
    model = OnboardingModel(
      OnboardingModel.Dependencies(
        config: pipeline.config, secrets: secrets, tester: tester, loginItem: loginItem,
        source: source, publisher: StubPublisherProvider(resolution: .ready(publisher)),
        clock: pipeline.clock),
      permission: flow)
  }

  func connectPublic(topic: String = "alerts") async {
    model.signIn = .publicTopics
    model.publicTopicText = topic
    await model.connect()
  }

  func connectWithToken() async {
    model.urlText = "ntfy.example.com"
    model.tokenText = "tk_secret"
    await model.connect()
  }

  /// The try step with the stream up, so Send is live.
  func ready() async -> Bool {
    await connectPublic()
    model.follow()
    await pipeline.supervisor?.start()
    _ = await eventually { pipeline.stream.liveConnectionCount == 1 }
    pipeline.stream.send(.open)
    return await eventually { model.canSend }
  }

  func stop() async {
    model.stop()
    await pipeline.supervisor?.stop()
  }
}

@MainActor @Suite struct OnboardingFirstRunTests {
  @Test func aPublicTopicConnectsWithoutAToken() async {
    let rig = WelcomeRig(test: .ok(topics: ["alerts"]))
    #expect(rig.model.step == .connect)
    await rig.connectPublic()
    #expect(rig.model.step == .see)
    #expect(rig.model.topics == ["alerts"] && rig.model.selectedTopic == "alerts")
    #expect(await rig.config.load().anonymous)
    #expect(await rig.config.load().url == "https://ntfy.sh")
    #expect(await rig.secrets.token() == nil)
    #expect(await rig.tester.calls.isEmpty)
  }

  @Test func aStoredTokenIsRemovedOnlyAfterAYes() async {
    let rig = WelcomeRig(test: .ok(topics: ["alerts"]))
    await rig.secrets.setToken("tk_old")
    await rig.connectPublic()
    #expect(rig.model.confirmsTokenRemoval && rig.model.step == .connect)
    #expect(await rig.secrets.token() == "tk_old")
    await rig.model.confirmTokenRemoval()
    #expect(rig.model.step == .see)
    #expect(await rig.secrets.token() == nil)
  }

  @Test func theCurlLineNeverHoldsTheToken() async {
    let rig = WelcomeRig()
    await rig.connectWithToken()
    let line = rig.model.curlCommand ?? ""
    #expect(line.contains("<your token>"))
    #expect(line.hasSuffix("https://ntfy.example.com/alerts"))
    #expect(!line.contains("tk_secret"))
    #expect(rig.model.tokenText.isEmpty)
    let open = WelcomeRig(test: .ok(topics: ["alerts"]))
    await open.connectPublic()
    #expect(open.model.curlCommand == "curl -d 'Hello from curl' https://ntfy.sh/alerts")
  }

  @Test func theFirstTopicIsChosenAndAFieldSubscribesOneWhenThereIsNone() async {
    let rig = WelcomeRig(test: .ok(topics: []))
    await rig.connectWithToken()
    #expect(rig.model.topics.isEmpty && rig.model.selectedTopic == nil)
    rig.model.newTopicText = "not a topic"
    await rig.model.subscribeTopic()
    #expect(rig.model.topicError != nil && rig.model.topics.isEmpty)
    rig.model.newTopicText = " builds "
    await rig.model.subscribeTopic()
    #expect(rig.model.selectedTopic == "builds" && rig.model.topicError == nil)
    #expect(await rig.config.load().extraTopics == ["builds"])
  }

  @Test func nothingIsSentWithoutAClickAndEachClickSendsOnce() async {
    let rig = WelcomeRig()
    #expect(await rig.ready())
    #expect(await rig.publisher.requests.isEmpty)
    await rig.publisher.hold()
    let first = Task { await rig.model.send() }
    #expect(await eventually { await rig.publisher.requests.count == 1 })
    await rig.model.send()
    await rig.publisher.release()
    await first.value
    #expect(await rig.publisher.requests.map(\.message) == ["Hello from this Mac"])
    #expect(await rig.publisher.requests.map(\.topic) == ["alerts"])
    await rig.stop()
  }

  @Test func sendWaitsForTheConnection() async {
    let rig = WelcomeRig()
    await rig.connectPublic()
    rig.model.follow()
    #expect(!rig.model.canSend)
    await rig.model.send()
    #expect(await rig.publisher.requests.isEmpty)
    await rig.stop()
  }

  @Test func arrivedOnlyAfterTheSentIdIsStored() async throws {
    let rig = WelcomeRig()
    #expect(await rig.ready())
    await rig.publisher.withholdEcho()
    await rig.model.send()
    #expect(rig.model.arrival == .waiting)
    try await rig.pipeline.history.append(rig.pipeline.message("someone-else"))
    #expect(rig.model.arrival == .waiting)
    try await rig.pipeline.history.append(rig.pipeline.message("sent-1"))
    #expect(await eventually { rig.model.arrival == .arrived })
    await rig.stop()
  }

  @Test func nothingYetAfterTwentySecondsNamesTheConnection() async {
    let rig = WelcomeRig()
    #expect(await rig.ready())
    await rig.publisher.withholdEcho()
    let sleepers = rig.clock.sleeperCount
    await rig.model.send()
    #expect(await eventually { rig.clock.sleeperCount > sleepers })
    rig.clock.advance(by: .seconds(19))
    #expect(rig.model.arrival == .waiting)
    rig.clock.advance(by: .seconds(1))
    #expect(await eventually { rig.model.arrival == .nothingYet })
    #expect(rig.model.arrivalText == "Nothing yet. Connected")
    await rig.stop()
  }

  @Test func aRefusedSendSaysTheTopicDoesNotAllowIt() async {
    let rig = WelcomeRig()
    #expect(await rig.ready())
    await rig.publisher.fail(with: .unauthorized)
    await rig.model.send()
    #expect(rig.model.arrivalText == "This topic does not allow sending.")
    await rig.stop()
  }

  @Test func theFirstWelcomeTicksOpenAtLoginAndOnlyDoneRegisters() async {
    let rig = WelcomeRig()
    rig.model.isFirstWelcome = true
    rig.model.reset()
    #expect(rig.model.launchAtLogin)
    await rig.connectPublic()
    #expect(rig.loginItem.state() == .notRegistered, "nothing before Done")
    #expect(await rig.model.finish())
    #expect(rig.loginItem.state() == .enabled)
  }

  @Test func setUpAgainShowsTheRealLoginState() {
    let off = WelcomeRig()
    off.model.reset()
    #expect(!off.model.launchAtLogin)
    let registered = WelcomeRig(loginItem: InMemoryLoginItem(.enabled))
    registered.model.reset()
    #expect(registered.model.launchAtLogin)
  }
}

@MainActor
private struct LaunchRig {
  let permissions = InMemoryNotificationPermission()
  let launch: WelcomeLaunch
  let shown = Counter()

  @MainActor final class Counter { var count = 0 }

  init() {
    let source = ManualPipelineSource()
    let flow = NotificationPermissionFlow(
      permissions: permissions, opener: RecordingOpener(), quitGuard: RecordingQuitGuard(),
      source: source, clock: FakeClock())
    let shown = shown
    launch = WelcomeLaunch(permission: flow) { shown.count += 1 }
  }
}

@MainActor @Suite struct WelcomeLaunchTests {
  @Test func noPermissionRequestBeforeTheWelcomeCloses() async {
    let rig = LaunchRig()
    await rig.launch.launched(dismissed: false, pipeline: PipelineFixture().handles)
    #expect(rig.shown.count == 1)
    #expect(await rig.permissions.requests == 0)
    await rig.launch.welcomeClosed()
    #expect(await rig.permissions.requests == 1)
    await rig.launch.welcomeClosed()
    #expect(await rig.permissions.requests == 1, "nobody is asked twice")
  }

  @Test func otherLaunchesAskAtOnce() async {
    for (dismissed, pipeline) in [
      (true, PipelineFixture().handles), (false, PipelineFixture(withServer: true).handles),
      (false, nil),
    ] {
      let rig = LaunchRig()
      await rig.launch.launched(dismissed: dismissed, pipeline: pipeline)
      #expect(rig.shown.count == 0)
      #expect(await rig.permissions.requests == 1)
    }
  }
}
