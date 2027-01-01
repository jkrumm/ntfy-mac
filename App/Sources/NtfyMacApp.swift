import AppIntents
import AppKit
import NtfyAppLogic
import NtfyClient
import NtfyCore
import NtfyPlatform
import SwiftUI
import UserNotifications

/// The composition root of the UI side: builds the model layer over the controller and hands it
/// to the scenes.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  /// Taken before anything else is built, so a second copy touches no config, history, login item
  /// or socket. Held for the life of the process; the kernel drops it when the process ends.
  private let instanceLease = AppDelegate.admitOrExit()
  private let router = ResponseRouter { Log.logger(.delivery).info("\($0, privacy: .public)") }
  private let responder: NotificationResponder
  private let controller: AppController
  private let onboarding = OnboardingState(defaults: .standard)
  let windows = WindowRouter()
  let model: AppModel
  /// The History window's model; the window starts and stops it.
  let historyModel: HistoryModel
  /// The Settings window's model; the window starts and stops it.
  let settingsModel: SettingsModel
  let onboardingModel: OnboardingModel
  private let welcome: WelcomeLaunch
  let coordinator: WindowCoordinator
  let updater: SparkleUpdater
  private let config: any ConfigStore
  private let clock: any NtfyCore.Clock
  private var endOfRun = HealthRun.End.quit

  override init() {
    let router = router
    let windows = windows
    responder = AppDelegate.notificationResponder(router: router, windows: windows)
    let updater = SparkleUpdater(
      disabled: ProcessInfo.processInfo.environment["NTFY_MAC_NO_SELF_UPDATE"] == "1",
      signing: BundleSigningInspector(bundle: Bundle.main.bundleURL),
      pins: FileTeamPinStore(
        url: FileTeamPinStore.defaultURL(applicationSupport: AppPipeline.applicationSupport())),
      log: { Log.logger(.interface).info("\($0, privacy: .public)") })
    self.updater = updater
    let controller = AppController(router: router, windows: windows, updates: updater)
    self.controller = controller
    let services = controller.services
    config = services.config
    clock = services.clock
    model = AppDelegate.appModel(controller: controller, services: services)
    historyModel = HistoryModel(
      source: controller, opener: WorkspaceLinkOpener(), clock: services.clock,
      config: services.config, configChanges: { ConfigWatcher().changes() },
      log: { Log.logger(.interface).info("\($0, privacy: .private)") })
    let configChanges: @Sendable () -> AsyncStream<Void> = { ConfigWatcher().changes() }
    let secrets = KeychainSecretStore()
    let tester = NtfyServerTester()
    let loginItem = SMAppServiceLoginItem()
    let permissionFlow = {
      AppDelegate.permissionFlow(controller: controller, services: services)
    }
    settingsModel = SettingsModel(
      SettingsModel.Dependencies(
        config: services.config, secrets: secrets,
        summaryKeys: KeychainSecretStore.summaryKey,
        summarizerMake: SummaryAdapter.make,
        deviceModelAvailable: { OnDeviceModel.isAvailable }, tester: tester,
        topicSource: ConfiguredTopicSource(config: services.config, secrets: secrets),
        source: controller, loginItem: loginItem, sounds: SystemSoundList(),
        preview: NSSoundPreview(), configChanges: configChanges,
        environment: ConfigEnvironment(ProcessInfo.processInfo.environment)),
      app: model, permission: permissionFlow(), windows: windows,
      log: { Log.logger(.interface).info("\($0, privacy: .private)") })
    let onboardingModel = AppDelegate.onboardingModel(
      controller: controller, services: services, secrets: secrets, tester: tester,
      loginItem: loginItem)
    self.onboardingModel = onboardingModel
    welcome = AppDelegate.welcomeLaunch(
      permission: permissionFlow(), model: onboardingModel, windows: windows)
    coordinator = AppDelegate.windowCoordinator(
      onboarding: onboarding, model: onboardingModel, welcome: welcome)
    super.init()
    registerIntentActions()
  }

  private static func notificationResponder(
    router: ResponseRouter, windows: WindowRouter
  ) -> NotificationResponder {
    NotificationResponder(
      handler: { await router.handle($0) }, onSummary: { await windows.showHistory() },
      onDigest: { await windows.showHistory(digest: $0) })
  }

  /// Here and not later: the system may start the app for an action.
  private func registerIntentActions() {
    let actions: any IntentActing = IntentActions(
      model: model, publisher: ConfiguredPublisherProvider.live(), clock: clock)
    AppDependencyManager.shared.add(dependency: actions)
  }

  private static func appModel(controller: AppController, services: AppServices) -> AppModel {
    AppModel(
      source: controller, meeting: services.meeting, config: services.config,
      permissions: UserNotificationPermissionProvider(center: services.center),
      clock: services.clock, configChanges: { ConfigWatcher().changes() },
      looks: services.health,
      log: { Log.logger(.interface).info("\($0, privacy: .private)") })
  }

  private static func onboardingModel(
    controller: AppController, services: AppServices, secrets: any SecretStore,
    tester: any ServerTesting, loginItem: any LoginItemControlling
  ) -> OnboardingModel {
    OnboardingModel(
      OnboardingModel.Dependencies(
        config: services.config, secrets: secrets, tester: tester, loginItem: loginItem,
        source: controller, publisher: ConfiguredPublisherProvider.live(), clock: services.clock,
        environment: ConfigEnvironment(ProcessInfo.processInfo.environment)),
      permission: permissionFlow(controller: controller, services: services))
  }

  private static func welcomeLaunch(
    permission: NotificationPermissionFlow, model: OnboardingModel, windows: WindowRouter
  ) -> WelcomeLaunch {
    WelcomeLaunch(permission: permission) {
      model.isFirstWelcome = true
      windows.showOnboarding()
    }
  }

  /// Closing the welcome dismisses it for good and lets the permission prompt show.
  private static func windowCoordinator(
    onboarding: OnboardingState, model: OnboardingModel, welcome: WelcomeLaunch
  ) -> WindowCoordinator {
    WindowCoordinator { window in
      guard window == .onboarding else { return }
      onboarding.dismiss()
      model.isFirstWelcome = false
      Task { await welcome.welcomeClosed() }
    }
  }

  private static func permissionFlow(
    controller: AppController, services: AppServices
  ) -> NotificationPermissionFlow {
    NotificationPermissionFlow(
      permissions: UserNotificationPermissionProvider(center: services.center),
      opener: WorkspaceLinkOpener(), quitGuard: ProcessQuitGuard(), source: controller,
      clock: services.clock)
  }

  /// The lease of the one running instance; a second copy quits here.
  private static func admitOrExit() -> (any InstanceLease)? {
    let log = Log.logger(.interface)
    let admission = SingleInstanceGate(
      lock: FileInstanceLock(
        url: FileInstanceLock.defaultURL(applicationSupport: AppPipeline.applicationSupport())),
      activator: RunningCopyActivator(
        bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.jkrumm.ntfy-mac"),
      log: { log.info("\($0, privacy: .public)") }
    ).admit()
    switch admission {
    case .run(let lease): return lease
    case .yield: exit(0)
    }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    // The center only keeps a weak reference, and it needs its delegate before the first
    // notification response is delivered.
    UNUserNotificationCenter.current().delegate = responder
    model.start()
    updater.start()
    let controller = controller
    let responses = controller.responses
    Task {
      for await outcome in responses { model.noteResponse(outcome) }
    }
    Task {
      await controller.start()
      // A first launch without a server opens the welcome window, once.
      await welcome.launched(
        dismissed: onboarding.isDismissed, pipeline: await controller.current())
    }
  }

  /// A second `open` of the running app, or a Dock icon click, arrives as a reopen: front the
  /// visible window, or open History when there is none.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    windows.reopen(hasVisibleWindows: flag)
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    Task { await model.refreshPermission() }
  }

  /// A user's quit asks first; a logout, a shutdown and an update go straight through.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    let event = NSAppleEventManager.shared().currentAppleEvent
    let origin = QuitPrompt.Origin(
      isUpdating: updater.isInstalling,
      isQuitAppleEvent: event?.eventClass == kCoreEventClass && event?.eventID == kAEQuitApplication
    )
    endOfRun = origin.endOfRun
    guard origin.asks else { return .terminateNow }
    switch askBeforeQuitting() {
    case .quit:
      return .terminateNow
    case .cancel:
      return .terminateCancel
    case .pause:
      // The app stays either way, so the save need not hold up this reply.
      Task { await pauseInsteadOfQuitting() }
      return .terminateCancel
    }
  }

  private func askBeforeQuitting() -> QuitPrompt.Choice {
    let alert = NSAlert()
    alert.messageText = "Quit ntfy-mac?"
    alert.informativeText = "No alerts arrive until you open it again."
    alert.addButton(withTitle: "Pause until 8:00")
    alert.addButton(withTitle: "Quit")
    alert.addButton(withTitle: "Cancel")
    NSApp.comeForward()
    switch alert.runModal() {
    case .alertFirstButtonReturn: return .pause
    case .alertSecondButtonReturn: return .quit
    default: return .cancel
    }
  }

  private func pauseInsteadOfQuitting() async {
    guard await QuitPrompt.perform(.pause, config: config, clock: clock) == .pauseNotSaved else {
      return
    }
    let alert = NSAlert()
    alert.messageText = "The pause was not saved."
    NSApp.comeForward()
    alert.runModal()
  }

  /// A bounded graceful stop: the stream ends and delivery settles, but never for long.
  func applicationWillTerminate(_ notification: Notification) {
    let controller = controller
    let endOfRun = endOfRun
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      await controller.stop(endingRun: endOfRun)
      done.signal()
    }
    _ = done.wait(timeout: .now() + .seconds(3))
    instanceLease?.release()
  }
}

#if !SNAPSHOT_HARNESS
  @main
#endif
struct NtfyMacApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  var body: some Scene {
    MenuBarExtra {
      MenuBarContent(
        model: delegate.model, windows: delegate.windows, coordinator: delegate.coordinator,
        updates: delegate.updater.menu)
    } label: {
      MenuBarLabel(
        model: delegate.model, windows: delegate.windows, coordinator: delegate.coordinator)
    }
    .menuBarExtraStyle(.window)

    Window(AppWindow.history.title, id: AppWindow.history.rawValue) {
      HistoryWindow(model: delegate.historyModel, windows: delegate.windows)
        .onOwnWindowKey { Task { await delegate.model.historyOpened() } }
        .keepsWindowLayout(AppWindow.history.rawValue)
    }
    .defaultSize(AppWindow.history.defaultSize)
    // Its entry in the Window menu.
    .keyboardShortcut("y")
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)

    Window(AppWindow.settings.title, id: AppWindow.settings.rawValue) {
      SettingsWindow(model: delegate.settingsModel, windows: delegate.windows)
    }
    .defaultSize(AppWindow.settings.defaultSize)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button("Settings…") { delegate.coordinator.show(.settings) }
          .keyboardShortcut(",")
      }
      HistoryExportCommands()
      HistoryMessageCommands()
    }

    Window(AppWindow.onboarding.title, id: AppWindow.onboarding.rawValue) {
      OnboardingWindow(model: delegate.onboardingModel)
    }
    .windowResizability(.contentSize)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
  }
}
