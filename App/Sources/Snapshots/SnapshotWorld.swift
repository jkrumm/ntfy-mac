#if SNAPSHOT_HARNESS
  import Foundation
  import NtfyAppLogic
  import NtfyCore
  import NtfyPlatform
  import NtfyStore

  /// What differs between the worlds the snapshots are drawn from.
  struct SnapshotWorldOptions {
    var seeded = true
    /// The busy week (`SnapshotFixtures.busy`) instead of the plain set.
    var busy = false
    /// The messages of the release pictures (`SnapshotFixtures.release`) instead of the plain set.
    var release = false
    /// Every message is read and done.
    var settled = false
    /// One more message, three days old and still open.
    var older = false
    /// One more message: a question that waits for an answer.
    var asking = false
    /// One more message: a long one with headings, a list, a link and code.
    var formatted = false
    /// How the stream fails; nil when it connects.
    var streamFailure: NtfyError?
    /// Without one only the local pipeline runs.
    var hasServer = true
    /// Nil for a server that is read without an account.
    var token: String? = "tk_snapshot"
    var gapHours: Double?
    var calm = false
    var failure: NtfyError?
    /// Set when the history cannot be opened: no pipeline runs.
    var historyFailure: NtfyError?
    var permission = NotificationPermission.allowed
    var composer = SnapshotPublisher.Mode.fail
    var welcomePublisher = SnapshotPublisher.Mode.deliver
    var accountTopics = ["home", "ci", "alerts"]
    var rejectsToken = false
    var config: @Sendable (inout Config, Date) -> Void = { _, _ in }

    private static let damagedHistory = NtfyError.storage(
      "history database error 14: unable to open database file")

    /// The state a surface needs; the same world serves both appearances.
    init(for target: SnapshotSpec.Target) {
      switch target {
      case .popover(let scenario):
        prepare(popover: scenario)
      case .history(let scenario):
        seeded = scenario != .empty
        if scenario == .busy { useBusySet() }
        asking = scenario == .answered
        formatted = scenario == .formatted || scenario == .largest
        if scenario == .unavailable { historyFailure = Self.damagedHistory }
        composer = scenario == .sending ? .hang : .fail
      case .settingsTenTopics:
        useTenTopics()
      case .settingsPublicTopics:
        usePublicTopics()
      case .onboarding(let scenario):
        prepare(onboarding: scenario)
      case .settings:
        break
      }
    }

    private mutating func prepare(onboarding scenario: OnboardingScenario) {
      if scenario == .refused { welcomePublisher = .refuse }
      if scenario == .connectFailed { rejectsToken = true }
      if scenario == .denied {
        permission = NotificationPermission(authorization: .denied)
        welcomePublisher = .garble
      }
      if scenario == .noTopics {
        accountTopics = []
        config = { config, _ in config.extraTopics = [] }
      }
    }

    private mutating func usePublicTopics() {
      token = nil
      config = { config, _ in
        config.url = SettingsModel.publicServer
        config.anonymous = true
        config.extraTopics = ["builds"]
      }
    }

    /// Three topics of the server, one seen in the history and six added here.
    private mutating func useTenTopics() {
      config = { config, _ in
        config.extraTopics = ["builds", "deploys", "backups", "garden", "weather", "printer"]
        config.topicSettings["deploys"] = TopicSettings(mute: true)
        config.topicSettings["backups"] = TopicSettings(minPriority: 4)
        config.topicSettings["weather"] = TopicSettings(hideFromAll: true)
        config.topicSettings["builds"] = TopicSettings(run: "/usr/local/bin/on-build")
      }
    }

    func gap(now: Date) -> HealthGap? {
      gapHours.map {
        HealthGap(
          from: now.addingTimeInterval(-$0 * 3600 - 300), to: now.addingTimeInterval(-300),
          caughtUp: 12)
      }
    }

    mutating func useReleaseSet() {
      release = true
      config = { config, _ in config.extraTopics = SnapshotFixtures.releaseTopics }
    }

    /// Ten topics in the settings, the deploys topic muted.
    private mutating func useBusySet() {
      busy = true
      config = { config, _ in
        config.extraTopics = SnapshotFixtures.busyTopics
        config.topicSettings["deploys"] = TopicSettings(mute: true)
      }
    }

    private mutating func prepare(popover scenario: PopoverScenario) {
      switch scenario {
      case .calm: settled = true
      case .away: (settled, calm) = (true, true)
      case .open, .chosen, .options, .tooltip: break
      case .older: older = true
      case .busy: useBusySet()
      case .question: asking = true
      case .paused, .presenting: hold(scenario)
      case .gap: gapHours = 3
      case .offline, .halted, .blocked, .failure, .setup, .noTopics: breakDown(scenario)
      }
    }

    private mutating func hold(_ scenario: PopoverScenario) {
      config = { config, now in
        let end = now.addingTimeInterval(95 * 60)
        if scenario == .paused {
          config.pausedUntil = end
        } else {
          config.meeting.presentingUntil = end
        }
      }
    }

    private mutating func breakDown(_ scenario: PopoverScenario) {
      switch scenario {
      case .offline: streamFailure = .serverUnreachable
      case .halted: streamFailure = .unauthorized
      case .blocked: permission = NotificationPermission(authorization: .denied)
      case .failure: failure = .storage("disk full")
      case .setup: (hasServer, seeded) = (false, false)
      case .noTopics: (streamFailure, seeded) = (.noTopics, false)
      default: break
      }
    }
  }

  /// Every model of the app over fakes and a history in a temp directory. Nothing in it touches
  /// the real config, Keychain, network, notification center, socket or login item.
  @MainActor
  struct SnapshotWorld {
    let directory: URL
    let windows = WindowRouter()
    let coordinator = WindowCoordinator { _ in }
    let app: AppModel
    let history: HistoryModel
    let settings: SettingsModel
    let onboarding: OnboardingModel
    private let supervisor: StreamSupervisor

    init(_ options: SnapshotWorldOptions, root: URL) async throws {
      let now = Date()
      directory = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

      let clock = SnapshotClock()
      let config = await Self.makeConfig(options, now: now, directory: directory)

      let store = try SQLiteHistoryStore.open(
        at: directory.appending(path: "history.sqlite"), server: "https://ntfy.example.com",
        clock: clock)
      if options.seeded { try await Self.seed(store, entries: Self.fixtures(options, now: now)) }

      let delivery = DeliveryService(
        poster: SnapshotPoster(), history: store, inbox: store, config: config, clock: clock)
      let ports = StreamSupervisor.Ports(
        stream: SnapshotStream(failure: options.streamFailure), poller: SnapshotPoller(),
        topics: SnapshotTopics(), cursor: SnapshotCursor(), history: store,
        delivery: SnapshotDelivery(), systemEvents: SnapshotSystemEvents(), clock: clock)
      supervisor = StreamSupervisor(ports: ports, options: StreamSupervisor.Options())
      let handles = Self.handles(
        store: store, delivery: delivery, supervisor: options.hasServer ? supervisor : nil,
        config: config, directory: directory)
      let source = SnapshotSource(handles: handles, failure: options.historyFailure)

      let permissions = SnapshotPermissions(permission: options.permission)
      let meeting = SnapshotMeeting(state: .inactive)
      app = AppModel(
        source: source, meeting: meeting, config: config, permissions: permissions, clock: clock,
        configChanges: { AsyncStream { _ in } }, looks: SnapshotLooks(gap: options.gap(now: now)))
      history = HistoryModel(
        source: source, opener: SnapshotLinkOpener(), clock: clock, config: config)
      history.publisher = SnapshotPublisherProvider(mode: options.composer)
      let secrets = SnapshotSecrets(token: options.token)
      let loginItem = SnapshotLoginItem(current: .enabled)
      let flow = { Self.flow(permissions, source: source, clock: clock) }
      settings = SettingsModel(
        SettingsModel.Dependencies(
          config: config, secrets: secrets, summaryKeys: SnapshotSecrets(token: nil),
          summarizerMake: { _, _, _, _, _ in nil }, deviceModelAvailable: { true },
          tester: SnapshotServerTester(),
          topicSource: SnapshotTopics(), source: source, loginItem: loginItem,
          sounds: SnapshotSounds(), preview: SnapshotPreview(),
          configChanges: { AsyncStream { _ in } }),
        app: app, permission: flow(), windows: windows)
      onboarding = OnboardingModel(
        Self.welcome(
          options, config: config, secrets: secrets, source: source, clock: clock),
        permission: flow())

      await supervisor.start()
      app.start()
      history.start()
      settings.start()
      await settle(options)
    }

    /// Waits until the panel has all it shows: its height is measured before it is drawn.
    private func settle(_ options: SnapshotWorldOptions) async {
      await app.refreshPermission()
      for _ in 0..<250 {
        let hasGlance = app.glance != nil || options.historyFailure != nil
        let hasFailed =
          app.receptionProblem != nil || app.connection == .noTopics || options.streamFailure == nil
        if hasGlance, hasFailed, app.connection != .connecting { break }
        try? await Task.sleep(for: .milliseconds(20))
      }
      await app.refresh()
      if let failure = options.failure { app.noteFailure("Not done", failure) }
      if options.calm {
        app.show(CalmReturn(count: 19, since: Date().addingTimeInterval(-2 * 3600)))
      }
      await history.refresh()
      await settings.reload()
    }

    private static func handles(
      store: SQLiteHistoryStore, delivery: DeliveryService, supervisor: StreamSupervisor?,
      config: FileConfigStore, directory: URL
    ) -> PipelineHandles {
      PipelineHandles(
        store: store, delivery: delivery, supervisor: supervisor,
        attachments: SnapshotAttachments(directory: directory),
        responses: ResponseHandler(
          delivery: delivery, inbox: store, config: config, opener: SnapshotLinkOpener(),
          clipboard: SnapshotClipboard(), presenter: SnapshotPresenter(),
          confirmer: SnapshotConfirmer(),
          runner: SnapshotActionRunner()))
    }

    /// The settings file of the world: a configured server, three topics, a few overrides, and
    /// whatever the scenario adds.
    private static func makeConfig(
      _ options: SnapshotWorldOptions, now: Date, directory: URL
    ) async -> FileConfigStore {
      var stored = Config(
        url: "https://ntfy.example.com", extraTopics: ["home", "ci", "alerts"],
        topicSettings: [
          "ci": TopicSettings(minPriority: 3, emoji: "🛠"),
          "home": TopicSettings(emoji: "🏠"),
          "alerts": TopicSettings(emoji: "🚨"),
        ])
      stored.sounds[3] = .named("Glass")
      stored.dismiss[2] = 6
      options.config(&stored, now)
      let config = FileConfigStore(url: directory.appending(path: "config.json"))
      do {
        try await config.save(stored)
      } catch {
        fatalError("cannot write the settings of the snapshot world: \(error)")
      }
      return config
    }

    private static func welcome(
      _ options: SnapshotWorldOptions, config: FileConfigStore, secrets: SnapshotSecrets,
      source: SnapshotSource, clock: SnapshotClock
    ) -> OnboardingModel.Dependencies {
      OnboardingModel.Dependencies(
        config: config, secrets: secrets,
        tester: SnapshotServerTester(
          topics: options.accountTopics, rejects: options.rejectsToken),
        loginItem: SnapshotLoginItem(current: .enabled), source: source,
        publisher: SnapshotPublisherProvider(mode: options.welcomePublisher), clock: clock)
    }

    private static func flow(
      _ permissions: SnapshotPermissions, source: SnapshotSource, clock: SnapshotClock
    ) -> NotificationPermissionFlow {
      NotificationPermissionFlow(
        permissions: permissions, opener: SnapshotSettingsOpener(), quitGuard: SnapshotQuitGuard(),
        source: source, clock: clock)
    }

    func stop() async {
      app.stop()
      history.stop()
      settings.stop()
      await supervisor.stop()
    }

    /// The plain set, or the busy week for the busy scenarios.
    private static func fixtures(_ options: SnapshotWorldOptions, now: Date)
      -> [SnapshotFixtures.Entry]
    {
      var entries =
        options.release
        ? SnapshotFixtures.release(now: now, asking: options.asking)
        : options.busy ? SnapshotFixtures.busy(now: now) : SnapshotFixtures.entries(now: now)
      if options.older { entries.append(SnapshotFixtures.forgotten(now: now)) }
      if options.asking { entries.append(SnapshotFixtures.asked(now: now)) }
      if options.formatted { entries.append(SnapshotFixtures.formatted(now: now)) }
      guard options.settled else { return entries }
      return entries.map { .init(message: $0.message, isRead: true, isAcknowledged: true) }
    }

    /// Writes the fixtures through the store's own interface, then sets their read and
    /// acknowledged state.
    private static func seed(_ store: SQLiteHistoryStore, entries: [SnapshotFixtures.Entry])
      async throws
    {
      for entry in entries {
        let message = entry.message
        try await store.append(message)
        if entry.isRead { try await store.markRead(topic: message.topic, id: message.id) }
        if entry.isAcknowledged {
          try await store.acknowledge(topic: message.topic, id: message.id)
        }
      }
    }
  }

  /// The pipeline of the snapshot world; it never rebuilds.
  struct SnapshotSource: PipelineSource {
    let handles: PipelineHandles
    let failure: NtfyError?
    func current() async -> PipelineHandles? { failure == nil ? handles : nil }
    func historyFailure() async -> NtfyError? { failure }
    func rebuilds() -> AsyncStream<Void> { AsyncStream { _ in } }
  }
#endif
