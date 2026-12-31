import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyIPC
import NtfyPlatform

/// Wires the app: resolves the configuration, follows the config file and hands each reading to
/// `PipelineRunner`, which owns the running pipeline. It decides nothing itself. It is also where the
/// UI gets the running pipeline from (`PipelineSource`, passed on to the runner).
actor AppController: PipelineSource {
  private enum Lifecycle { case new, starting, running, stopped }

  nonisolated let services: AppServices
  private let runner: PipelineRunner
  /// Tells the user when nothing can arrive any more.
  private let alarm: ReceiveAlarm
  private let secrets = KeychainSecretStore()
  private let log = Log.logger(.delivery)
  private var lifecycle = Lifecycle.new
  /// The meeting mode as last read from a readable config file.
  private var meetingMode = MeetingMode.off
  private var watcher: Task<Void, Never>?
  /// What asks for a reload: a config edit, a retry or an unlock. `watcher` alone consumes it.
  private let reloads: AsyncStream<Void>
  private let requestReload: AsyncStream<Void>.Continuation
  private let retry: ReloadRetry
  private var reloadSources: [Task<Void, Never>] = []
  private var permissionTask: Task<Void, Never>?
  private var ipc: IPCServer?

  private let updates: any UpdateControlling
  /// How notification responses ended, buffered until the model follows them.
  nonisolated let responses: AsyncStream<ResponseOutcome>

  init(router: ResponseRouter, windows: WindowRouter, updates: any UpdateControlling) {
    let (responses, responded) = AsyncStream.makeStream(of: ResponseOutcome.self)
    self.responses = responses
    self.updates = updates
    let (reloads, requestReload) = AsyncStream.makeStream(
      of: Void.self, bufferingPolicy: .bufferingNewest(1))
    self.reloads = reloads
    self.requestReload = requestReload
    let retry = ReloadRetry(clock: SystemClock()) { requestReload.yield() }
    self.retry = retry
    let config = FileConfigStore()
    let center = LiveNotificationCenter(log: {
      Log.logger(.delivery).info("\($0, privacy: .private)")
    })
    let meeting = MeetingMonitor(
      source: SystemMeetingSignalSource(), clock: SystemClock(),
      log: { Log.logger(.meeting).info("\($0, privacy: .private)") })
    let entitlements = ProcessEntitlements()
    // Posts what the app says about itself, also while there is no pipeline.
    let ownPoster = UserNotificationPoster(
      center: center, images: NoImageFetcher(), entitlements: entitlements,
      log: { Log.logger(.delivery).info("\($0, privacy: .private)") })
    let services = AppServices(
      config: config, center: center, router: router, clock: SystemClock(), windows: windows,
      responded: { responded.yield($0) }, meeting: meeting, entitlements: entitlements,
      health: AppController.healthRecorder(),
      gapNotice: GapNotice(
        poster: ownPoster, config: config, meeting: meeting, clock: SystemClock(),
        log: { Log.logger(.delivery).info("\($0, privacy: .public)") }))
    self.services = services
    let log = Log.logger(.delivery)
    runner = PipelineRunner(
      factory: AppPipelineFactory(services: services), retry: retry,
      log: { log.info("\($0, privacy: .private)") },
      logFailure: { log.error("\($0, privacy: .public)") })
    alarm = ReceiveAlarm(
      source: runner, poster: ownPoster,
      config: services.config, meeting: services.meeting, clock: services.clock,
      log: { log.error("\($0, privacy: .public)") })
  }

  private static func healthRecorder() -> HealthRecorder {
    let log = Log.logger(.store)
    return HealthRecorder(
      store: FileHealthStore(
        url: FileHealthStore.defaultURL(applicationSupport: AppPipeline.applicationSupport())),
      usage: ProcessUsageReader(), clock: SystemClock(),
      log: { log.error("\($0, privacy: .private)") })
  }

  private var isActive: Bool { lifecycle == .starting || lifecycle == .running }

  /// Migrates the token, builds the first pipeline and starts following the config file. The
  /// authorization prompt runs on its own task: startup never waits for the user. A `stop()` that
  /// arrives while this is suspended wins: nothing is built after it, and a pipeline that was
  /// being built is shut down again.
  func start() async {
    guard lifecycle == .new else { return }
    lifecycle = .starting
    startIPC()
    // Subscribed first, so an edit while the first pipeline is being built is not missed.
    followReloadSources()
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    // The first suspension: a `stop()` from here on finds a run to end.
    await services.health.start(app: version ?? Version.current)
    await alarm.start()
    await migrateToken()
    guard isActive else { return }
    await cleanLegacyInstall()
    guard isActive else { return }
    permissionTask = Task { await self.requestPermissionOnce() }
    await reload()
    guard lifecycle == .starting else { return }
    lifecycle = .running
    // The only caller of `reload()` after the first one, so it never runs twice at once.
    watcher = Task {
      for await _ in reloads { await self.reload() }
    }
  }

  private func followReloadSources() {
    let changes = ConfigWatcher().changes()
    let events = SystemEventMonitor().events()
    reloadSources = [
      Task { [requestReload] in
        for await _ in changes { requestReload.yield() }
      },
      Task { [retry] in
        for await event in events where event == .screenUnlocked { await retry.unlocked() }
      },
    ]
  }

  /// Stops following the config and tears the pipeline down. Idempotent.
  func stop(endingRun how: HealthRun.End) async {
    guard lifecycle != .stopped else { return }
    lifecycle = .stopped
    // First, so a teardown that runs into the quit's time limit has left the end on disk.
    await services.health.end(how)
    await ipc?.stop()
    ipc = nil
    await services.meeting.stop()
    permissionTask?.cancel()
    permissionTask = nil
    await alarm.stop()
    await services.gapNotice.stop()
    await retry.stop()
    for source in reloadSources { source.cancel() }
    reloadSources = []
    watcher?.cancel()
    await watcher?.value
    watcher = nil
    await runner.stop()
  }

  /// What runs, nil while a pipeline is being rebuilt or the history cannot be opened. Without a
  /// configured server it is the local pipeline.
  func current() async -> PipelineHandles? { await runner.current() }

  func historyFailure() async -> NtfyError? { await runner.historyFailure() }

  nonisolated func rebuilds() -> AsyncStream<Void> { runner.rebuilds() }

  // MARK: Socket

  /// The socket outlives pipeline rebuilds: its handler asks this controller for the pipeline
  /// each time. A socket that cannot be bound is logged; the stream still runs.
  private func startIPC() {
    let log = Log.logger(.ipc)
    let handler = IPCRequestHandler(
      pipeline: { await self.current() }, config: services.config,
      permissions: UserNotificationPermissionProvider(center: services.center),
      clock: services.clock, loginItem: SMAppServiceLoginItem(), meeting: services.meeting,
      updates: updates,
      log: { log.error("\($0, privacy: .public)") })
    let server = IPCServer(
      path: SocketPath.default(applicationSupport: AppPipeline.applicationSupport()),
      log: { log.error("\($0, privacy: .public)") },
      handler: { await handler.handle($0) })
    do throws(IPCError) {
      try server.start()
      ipc = server
    } catch {
      log.error("socket not started: \(String(describing: error), privacy: .public)")
    }
  }

  // MARK: Reload

  private func reload() async {
    guard isActive else { return }
    await syncMeetingDetection()
    let outcome = await resolve()
    guard isActive else { return }
    await runner.apply(outcome)
  }

  /// Runs the meeting detection only while the mode asks for it, so a user who never turned it
  /// on has no listeners and no reads. Delivery is told, because turning the mode off (or the
  /// override) can end a hold with nothing else to wake it.
  private func syncMeetingDetection() async {
    do throws(NtfyError) {
      meetingMode = try await services.config.loadChecked().meeting.mode
    } catch {
      // A half-written file is not "mode off": keep the last known mode.
      let kept = meetingMode.rawValue
      log.error(
        "meeting mode not read, keeping \(kept, privacy: .public): \(String(describing: error), privacy: .public)"
      )
    }
    // A stop() that ran during the read wins; nothing starts after it.
    guard isActive else { return }
    if meetingMode == .pause {
      await services.meeting.start()
      if !isActive { await services.meeting.stop() }
    } else {
      await services.meeting.stop()
    }
    await runner.current()?.delivery.recheckHold()
  }

  /// Anything that cannot be read or validated is `.failed`, never `.unconfigured`: a
  /// half-written file or a Keychain hiccup must not stop a healthy stream.
  private func resolve() async -> SettingsOutcome {
    let config: Config
    do throws(NtfyError) {
      config = try await services.config.loadChecked()
    } catch {
      return .failed("config file: \(error)")
    }
    let token: String?
    do throws(NtfyError) {
      token = try await secrets.token()
    } catch {
      return .failed("keychain: \(error)")
    }
    do {
      let resolution = try ConfigResolver.resolve(
        config: config, keychainToken: token,
        environment: ConfigEnvironment(ProcessInfo.processInfo.environment))
      guard case .configured(let settings) = resolution else { return .unconfigured }
      return .resolved(settings)
    } catch {
      return .failed(error.description)
    }
  }

  // MARK: Launch tasks

  private func migrateToken() async {
    do throws(NtfyError) {
      let outcome = try await ConfigTokenMigration(config: services.config, secrets: secrets).run()
      log.info("token migration: \(String(describing: outcome), privacy: .public)")
    } catch {
      log.error("token migration failed: \(String(describing: error), privacy: .public)")
    }
  }

  /// Removes what a 1.x install left behind (service, daemon, helper app, old binary and logs)
  /// before anything starts. The cheap check runs first; only when it finds something does the
  /// full cleanup run, which also scans Launch Services. Never throws.
  private func cleanLegacyInstall() async {
    let cleanup = LegacyInstallCleanup.live(
      home: FileManager.default.homeDirectoryForCurrentUser,
      runningExecutable: Bundle.main.executableURL)
    guard !(await cleanup.detect(scope: .quick)).found.isEmpty else { return }
    let report = await cleanup.run()
    log.info(
      "1.x cleanup: removed \(report.removed, privacy: .private), failed \(report.failed, privacy: .private)"
    )
    if !report.failed.isEmpty {
      log.error("1.x cleanup: \(report.failed.count) step(s) failed; run: ntfy-mac migrate")
    }
  }

  /// Asks for notification permission when the system has not been asked yet. The process is kept
  /// from exiting while the prompt is open.
  private func requestPermissionOnce() async {
    let provider = UserNotificationPermissionProvider(center: services.center)
    var permission = await provider.current()
    if permission.authorization == .notDetermined {
      let guardrail = ProcessActivity(
        options: [.automaticTerminationDisabled, .suddenTerminationDisabled],
        reason: "notification authorization prompt")
      permission = await provider.requestAuthorization()
      guardrail.end()
    }
    let problems = permission.problems.map(\.code).joined(separator: ",")
    log.info("notification permission problems: [\(problems, privacy: .public)]")
  }
}
