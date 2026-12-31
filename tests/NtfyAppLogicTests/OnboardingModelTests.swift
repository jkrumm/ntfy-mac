import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

@MainActor
private struct OnboardingRig {
  let config = InMemoryConfigStore()
  let secrets = InMemorySecretStore()
  let tester: ScriptedServerTester
  let loginItem: InMemoryLoginItem
  let permissions: InMemoryNotificationPermission
  let opener: RecordingOpener
  let quitGuard = RecordingQuitGuard()
  let pipeline = PipelineFixture()
  let source = ManualPipelineSource()
  let model: OnboardingModel

  init(
    test: ServerTestResult = .ok(topics: ["alerts"]),
    permission: NotificationPermission = NotificationPermission(authorization: .notDetermined),
    afterRequest: NotificationPermission = .allowed,
    loginItem: InMemoryLoginItem = InMemoryLoginItem(),
    opener: RecordingOpener = RecordingOpener()
  ) {
    tester = ScriptedServerTester(test)
    self.loginItem = loginItem
    permissions = InMemoryNotificationPermission(permission, afterRequest: afterRequest)
    self.opener = opener
    source.set(pipeline.handles)
    let flow = NotificationPermissionFlow(
      permissions: permissions, opener: opener, quitGuard: quitGuard, source: source,
      clock: pipeline.clock)
    model = OnboardingModel(
      OnboardingModel.Dependencies(
        config: config, secrets: secrets, tester: tester, loginItem: loginItem, source: source,
        publisher: StubPublisherProvider(resolution: .notConfigured), clock: pipeline.clock),
      permission: flow)
  }
}

@MainActor @Suite struct OnboardingModelTests {
  @Test func aTokenSignInSavesOnSuccessAndMovesOn() async {
    let rig = OnboardingRig(test: .ok(topics: ["alerts", "ops"]))
    #expect(!rig.model.canConnect)
    rig.model.urlText = "ntfy.example.com"
    rig.model.tokenText = "tk_x"
    #expect(rig.model.canConnect)
    await rig.model.connect()
    #expect(rig.model.step == .see)
    #expect(rig.model.topics == ["alerts", "ops"])
    #expect(await rig.config.load().url == "https://ntfy.example.com")
    #expect(await rig.config.load().token == nil)
    #expect(await rig.secrets.token() == "tk_x\nhttps://ntfy.example.com")
    #expect(rig.model.tokenText.isEmpty)
  }

  @Test(arguments: [
    ServerTestResult.unauthorized, .unreachable, .insecure, .redirected, .invalid(reason: "no"),
  ])
  func aFailedTestSavesNothingAndStaysOnTheStep(result: ServerTestResult) async {
    let rig = OnboardingRig(test: result)
    rig.model.urlText = "https://ntfy.example.com"
    rig.model.tokenText = "tk_x"
    await rig.model.connect()
    #expect(rig.model.serverTest == .finished(result))
    #expect(rig.model.step == .connect)
    #expect(await rig.config.load().url == nil)
    #expect(await rig.secrets.token() == nil)
  }

  @Test func unchecking_anEnabledLoginItem_turnsItOff() async {
    let rig = OnboardingRig(loginItem: InMemoryLoginItem(.enabled))
    rig.model.reset()
    #expect(rig.model.launchAtLogin)
    rig.model.launchAtLogin = false
    #expect(await rig.model.finish())
    #expect(rig.loginItem.state() == .notRegistered)
  }

  // MARK: Notifications

  @Test func theAuthorizationPromptHoldsTheQuitGuardAndUpdatesTheState() async {
    let rig = OnboardingRig()
    await rig.model.refreshPermission()
    #expect(rig.model.permission.canRequest)
    await rig.model.permission.requestAuthorization()
    #expect(rig.quitGuard.holds == 1 && rig.quitGuard.releases == 1)
    #expect(rig.model.permission.permission == .allowed)
    #expect(await rig.permissions.requests == 1)
    await rig.model.permission.requestAuthorization()
    #expect(await rig.permissions.requests == 1, "already determined, no second prompt")
  }

  @Test func aDeniedPermissionOffersSystemSettingsAndRechecks() async throws {
    let rig = OnboardingRig(permission: NotificationPermission(authorization: .denied))
    await rig.model.refreshPermission()
    let flow = rig.model.permission
    #expect(flow.needsSystemSettings && !flow.canRequest)
    await flow.openSystemSettings()
    #expect(rig.opener.opened == [try #require(NotificationSettingsLink.appPane)])
    await rig.permissions.set(.allowed)
    await rig.model.refreshPermission()
    #expect(!flow.needsSystemSettings && flow.problems.isEmpty)
  }

  @Test func theDeepLinkFallsBackToThePaneWhenTheAppIdIsRefused() async {
    let opener = RecordingOpener { !$0.absoluteString.contains("id=") }
    let rig = OnboardingRig(
      permission: NotificationPermission(authorization: .denied), opener: opener)
    await rig.model.permission.openSystemSettings()
    #expect(
      opener.opened.map(\.absoluteString) == [
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.jkrumm.ntfy-mac",
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
      ])
  }

  @Test func alertsOffNeedsSystemSettingsToo() async {
    let rig = OnboardingRig(
      permission: NotificationPermission(authorization: .authorized, alertStyle: .none))
    await rig.model.refreshPermission()
    #expect(rig.model.permission.needsSystemSettings)
  }

  @Test func scheduledSummaryAndTimeSensitiveWarnAboutLateAndQuietNotifications() async {
    let rig = OnboardingRig(
      permission: NotificationPermission(
        authorization: .authorized, timeSensitive: .disabled, scheduledSummary: .enabled))
    await rig.model.refreshPermission()
    let flow = rig.model.permission
    #expect(flow.scheduledSummaryWarning?.contains("delivered late") == true)
    #expect(flow.timeSensitiveWarning?.contains("Focus") == true)
    await rig.permissions.set(.allowed)
    await rig.model.refreshPermission()
    #expect(flow.scheduledSummaryWarning == nil && flow.timeSensitiveWarning == nil)
  }

  @Test func aTestNotificationGoesThroughTheDeliveryPath() async {
    let rig = OnboardingRig(permission: .allowed)
    await rig.model.permission.sendTestNotification()
    #expect(rig.model.permission.testState == .sent)
    #expect(await eventually { await rig.pipeline.poster.posted.count == 1 })
  }

  @Test func aTestNotificationWithoutAPipelineSaysSo() async {
    let rig = OnboardingRig(permission: .allowed)
    rig.source.set(nil)
    await rig.model.permission.sendTestNotification()
    guard case .failed(let reason) = rig.model.permission.testState else {
      Issue.record("expected a failure")
      return
    }
    #expect(reason.contains("starting"))
  }
}
