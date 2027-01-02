import Foundation
import NtfyAppLogic
import NtfyClient
import NtfyCore
import NtfyPlatform
import NtfyStore

/// What outlives a pipeline rebuild.
struct AppServices: Sendable {
  let config: FileConfigStore
  let center: LiveNotificationCenter
  let router: ResponseRouter
  let clock: SystemClock
  let windows: WindowRouter
  /// Told how each notification click or button ended.
  let responded: @Sendable (ResponseOutcome) -> Void
  /// The meeting detection, which runs only while the meeting mode is on.
  let meeting: MeetingMonitor
  /// The entitlements the app was signed with; time-sensitive needs one.
  let entitlements: any EntitlementProbing
  /// One per run of the app.
  let health: HealthRecorder
  /// Says when a long stretch without receiving has ended.
  let gapNotice: GapNotice
}

/// Everything that runs for one resolved configuration: store, delivery, response handling and
/// the stream. Built once per configuration; a changed connection setting means `shutdown()`
/// and a new pipeline. Without a configured server it is the local pipeline: the same store,
/// delivery and response handling under the `local` origin, and no stream, so `ntfy-mac notify`
/// and acknowledging its messages work before `setup`.
final class AppPipeline: Sendable {
  /// How often old history is pruned.
  static let retentionInterval: Duration = .seconds(60 * 60)

  private let services: AppServices
  let store: SQLiteHistoryStore
  let delivery: DeliveryService
  /// Nil in the local pipeline.
  let supervisor: StreamSupervisor?
  let attachments: any AttachmentFetching
  /// Posts the digest of what was missed when the user returns.
  let digest: AwayDigestRunner
  /// Behind the banner buttons and the History window's action buttons.
  let responses: ResponseHandler
  /// Starts the topics' scripts; nil in the local pipeline.
  private let scripts: ScriptDispatcher?
  private let retention: Task<Void, Never>
  /// Hands the stream's status to the health record.
  private let connectionRecord: Task<Void, Never>?

  /// Opens the store and starts everything; `settings` nil starts the local pipeline. Throws
  /// only when the history cannot be opened.
  static func start(settings: Settings?, services: AppServices) async throws(NtfyError)
    -> AppPipeline
  {
    let log = Log.logger(.delivery)
    let store = try SQLiteHistoryStore.open(
      at: StoreLocation.databaseURL(applicationSupport: applicationSupport()),
      server: settings?.origin ?? ServerOrigin.local, clock: services.clock)
    let poster = UserNotificationPoster(
      center: services.center, images: images(settings: settings),
      entitlements: services.entitlements,
      log: { log.info("\($0, privacy: .private)") })
    let delivery = DeliveryService(
      poster: poster, history: store, inbox: store, config: services.config,
      clock: services.clock, meeting: services.meeting, presence: SystemEventMonitor(),
      log: { log.info("\($0, privacy: .private)") },
      trace: { log.notice("\($0, privacy: .public)") })

    await delivery.start()
    await poster.restoreDeliveredCategories(inbox: store, config: services.config.load())
    await delivery.reconcile()
    let responses =
      responseHandler(settings: settings, store: store, delivery: delivery, services: services)
    await services.router.use { services.responded(await responses.handle($0)) }

    var supervisor: StreamSupervisor?
    var connectionRecord: Task<Void, Never>?
    var scripts: ScriptDispatcher?
    if let settings {
      var options = options(settings: settings, delivery: delivery)
      let health = services.health
      let dispatcher = scriptDispatcher(settings: settings, services: services)
      scripts = dispatcher
      options.onStored = {
        await health.received($0)
        await dispatcher.enqueue($0)
      }
      let stream = StreamSupervisor(
        ports: ports(settings: settings, store: store, delivery: delivery, services: services),
        options: options)
      connectionRecord = recordConnection(of: stream, services: services)
      supervisor = stream
    }
    let digest = AwayDigestRunner(
      events: SystemEventMonitor(), config: services.config, inbox: store,
      poster: poster, record: services.health, status: statusSource(supervisor),
      clock: services.clock, summarizers: summarizers(), meeting: services.meeting,
      gap: services.gapNotice, log: { log.info("\($0, privacy: .private)") })
    await digest.start()
    // Before the stream starts, so the digest can claim what the first catch-up finds.
    await delivery.setSummaryOwner(digest)
    await supervisor?.start()
    return AppPipeline(
      services: services, store: store, delivery: delivery, supervisor: supervisor,
      attachments: attachments(settings: settings), digest: digest,
      connectionRecord: connectionRecord, responses: responses, scripts: scripts)
  }

  /// Subscribes before the stream starts, so no status is missed.
  private static func recordConnection(of stream: StreamSupervisor, services: AppServices)
    -> Task<Void, Never>
  {
    let statuses = stream.status
    let health = services.health
    let gapNotice = services.gapNotice
    return Task {
      for await status in statuses {
        if let gap = await health.connection(status) { await gapNotice.note(gap) }
      }
    }
  }

  private static func scriptDispatcher(settings: Settings, services: AppServices)
    -> ScriptDispatcher
  {
    let log = Log.logger(.delivery)
    return ScriptDispatcher(
      server: settings.url, hasToken: settings.token != nil, config: services.config,
      runner: PosixScriptRunner(),
      failures: FileScriptFailureStore(
        url: FileScriptFailureStore.defaultURL(applicationSupport: applicationSupport())),
      clock: services.clock, log: { log.error("\($0, privacy: .private)") })
  }

  /// Who may write the extra line of the away digest.
  private static func summarizers() -> SummarizerProvider {
    SummarizerProvider(
      keys: KeychainSecretStore.summaryKey, make: SummaryAdapter.make,
      device: OnDeviceModel.summarizer)
  }

  private init(
    services: AppServices, store: SQLiteHistoryStore, delivery: DeliveryService,
    supervisor: StreamSupervisor?, attachments: any AttachmentFetching, digest: AwayDigestRunner,
    connectionRecord: Task<Void, Never>?, responses: ResponseHandler, scripts: ScriptDispatcher?
  ) {
    self.scripts = scripts
    self.connectionRecord = connectionRecord
    self.responses = responses
    self.services = services
    self.digest = digest
    self.attachments = attachments
    self.store = store
    self.delivery = delivery
    self.supervisor = supervisor
    retention = Task { [store, clock = services.clock, health = services.health] in
      await Self.pruneForever(store: store, clock: clock, health: health)
    }
  }

  /// The router is detached first, so a click in the next moments cannot reach a stopping
  /// delivery; then supervisor, retention loop, delivery, and last the store is closed.
  func shutdown() async {
    await services.router.use(nil)
    await supervisor?.stop()
    await scripts?.stop()
    connectionRecord?.cancel()
    await connectionRecord?.value
    await services.health.connection(.stopped)
    await digest.stop()
    retention.cancel()
    await retention.value
    await delivery.shutdown()
    do throws(NtfyError) {
      try store.close()
    } catch {
      Log.logger(.store).error("history not closed: \(String(describing: error), privacy: .public)")
    }
  }

  // MARK: Wiring

  /// The digest waits for the supervisor's catch-up; the local pipeline has none.
  private static func statusSource(_ supervisor: StreamSupervisor?)
    -> AwayDigestRunner.StatusSource?
  {
    guard let supervisor else { return nil }
    return { supervisor.status }
  }

  /// Local messages carry no attachment, so the local pipeline fetches nothing.
  private static func images(settings: Settings?) -> any ImageFetching {
    guard let settings else { return NoImageFetcher() }
    let token = settings.token
    return URLSessionImageFetcher(
      server: settings.url, token: { token }, allowInsecure: settings.allowInsecure)
  }

  /// The History window previews attachments of the configured server; the local pipeline has
  /// none.
  private static func attachments(settings: Settings?) -> any AttachmentFetching {
    guard let settings else { return NoAttachmentFetcher() }
    let token = settings.token
    return URLSessionAttachmentFetcher(
      server: settings.url, token: { token }, allowInsecure: settings.allowInsecure)
  }

  private static func responseHandler(
    settings: Settings?, store: SQLiteHistoryStore, delivery: DeliveryService,
    services: AppServices
  ) -> ResponseHandler {
    let log = Log.logger(.delivery)
    return ResponseHandler(
      delivery: delivery, inbox: store, config: services.config, opener: WorkspaceLinkOpener(),
      clipboard: PasteboardWriter(), presenter: RoutedHistoryPresenter(windows: services.windows),
      confirmer: AlertConfirmer(),
      runner: URLSessionHTTPActionRunner(
        allowPrivateNetwork: { await services.config.load().allowPrivateNetworkActions },
        ownServer: settings?.url),
      server: settings?.url, hosts: SystemHostResolver(),
      log: { log.info("\($0, privacy: .private)") })
  }

  private static func ports(
    settings: Settings, store: SQLiteHistoryStore, delivery: DeliveryService,
    services: AppServices
  ) -> StreamSupervisor.Ports {
    let log = Log.logger(.stream)
    let diagnostics: @Sendable (String) -> Void = { log.debug("\($0, privacy: .private)") }
    return StreamSupervisor.Ports(
      stream: URLSessionMessageStream(
        base: settings.url, token: settings.token, allowInsecure: settings.allowInsecure,
        diagnostics: diagnostics),
      poller: NtfyPoller(
        base: settings.url, token: settings.token, allowInsecure: settings.allowInsecure,
        diagnostics: diagnostics),
      topics: accountTopics(settings: settings),
      cursor: FileCursorStore(), history: store, delivery: delivery,
      systemEvents: SystemEventMonitor(), clock: services.clock)
  }

  /// Without a token there is no account to ask; only the typed topics are read.
  private static func accountTopics(settings: Settings) -> any TopicSource {
    guard let token = settings.token else { return NoAccountTopics() }
    return NtfyAccountClient(
      base: settings.url, token: token, allowInsecure: settings.allowInsecure)
  }

  private static func options(settings: Settings, delivery: DeliveryService)
    -> StreamSupervisor.Options
  {
    let log = Log.logger(.stream)
    var options = StreamSupervisor.Options()
    options.selection = settings.topicSelection
    options.log = { log.info("\($0, privacy: .private)") }
    options.trace = { log.notice("\($0, privacy: .public)") }
    options.sink = delivery.eventSink()
    options.activity = {
      let activity = ProcessActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "ntfy stream")
      return { activity.end() }
    }
    return options
  }

  // MARK: Retention

  private static func pruneForever(
    store: SQLiteHistoryStore, clock: SystemClock, health: HealthRecorder
  ) async {
    let log = Log.logger(.store)
    while !Task.isCancelled {
      do throws(NtfyError) {
        let dropped = try await store.prune(policy: RetentionPolicy(), now: clock.now())
        if dropped > 0 { log.info("pruned \(dropped, privacy: .private) history rows") }
      } catch {
        log.error("history not pruned: \(String(describing: error), privacy: .private)")
      }
      await health.tick()
      do { try await clock.sleep(for: retentionInterval) } catch { return }
    }
  }

  static func applicationSupport() -> URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appending(
        path: "Library/Application Support", directoryHint: .isDirectory)
  }
}

/// Builds the app's pipeline over the real adapters.
struct AppPipelineFactory: PipelineFactory {
  let services: AppServices

  func start(settings: Settings?) async throws(NtfyError) -> any RunningPipeline {
    try await AppPipeline.start(settings: settings, services: services)
  }
}

extension AppPipeline: RunningPipeline {
  /// What the socket handler may use of this pipeline.
  var handles: PipelineHandles {
    PipelineHandles(
      store: store, delivery: delivery, supervisor: supervisor, attachments: attachments,
      digest: digest, responses: responses)
  }
}
