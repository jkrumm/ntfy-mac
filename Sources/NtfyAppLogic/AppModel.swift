import Foundation
import NtfyCore
import Observation

/// What the menu bar and the windows show, and the actions they trigger.
///
/// It follows the running pipeline through `PipelineSource` and attaches again each time one is
/// built or torn down: the supervisor's status stream and the history change signal feed it
/// while one runs. The pause (`Config.pausedUntil`) follows the config file through
/// `configChanges` (the file watcher in production, so a `ntfy-mac pause` from a terminal shows
/// up), through a re-read on every history signal and rebuild, and through a timer for its end.
/// Everything is plain values; views read the properties and call the actions.
@MainActor @Observable
public final class AppModel {
  public static let defaultRecentLimit = 8
  /// Without a connection for this long, the menu bar says so.
  public nonisolated static let cutOffAfter: Duration = .seconds(120)
  /// Changes that come within this of the first one load the glance once.
  static let glanceDelay: Duration = .seconds(1)

  public private(set) var connection = ConnectionSummary.connecting {
    didSet { followConnection() }
  }
  /// What is open, recovered and new, without the topics kept out of "All messages". Its
  /// `since` is the look before the last time the menu was opened. Nil without a history.
  public private(set) var glance: Glance?
  /// Newest first.
  public private(set) var recent: [MessageRow] = []
  /// "Read All" has something to mark.
  public private(set) var canReadAll = false
  /// The end of a pause that is still running, nil when notifications are on.
  public private(set) var pausedUntil: Date?
  /// Nil until the first check.
  public private(set) var permission: NotificationPermission?
  /// What the meeting detection reports, whatever the mode is. Follows the injected provider.
  public private(set) var detectedMeeting = MeetingState.inactive
  /// The meeting settings as last read from the config; an override that has ended is dropped.
  public private(set) var meetingSettings = MeetingSettings()
  /// Why the last "I am presenting" change could not be stored; cleared by the next one that
  /// works.
  public internal(set) var presentingError: String?

  /// What the last action could not save, until one works.
  public internal(set) var actionFailure: String?
  /// The buttons of the panel that are running.
  @ObservationIgnored var runningActions: Set<ActionID> = []

  /// The last look at the menu or the History window.
  private var lookedAt: Date?
  /// No connection for `cutOffAfter`.
  private(set) var isCutOff = false
  /// When the connection was lost, nil while there is one or none is expected.
  private(set) var lostAt: Date?
  /// The newest stretch without reception, as the health record has it.
  private(set) var lastGap: HealthGap?
  /// A calm return, shown until the panel was opened once.
  var away: CalmReturn?
  /// The end of the gap whose notice was closed.
  var dismissedGap: Date?

  @ObservationIgnored let source: any PipelineSource
  @ObservationIgnored let looks: (any LookRecording)?
  @ObservationIgnored private var glanceSince: Date?
  @ObservationIgnored private var lastGlance: Task<Void, Never>?
  @ObservationIgnored private var pendingGlance: Task<Void, Never>?
  @ObservationIgnored private var cutOff: Task<Void, Never>?
  @ObservationIgnored let meeting: any MeetingStateProviding
  @ObservationIgnored let config: any ConfigStore
  @ObservationIgnored let permissions: any NotificationPermissionProviding
  @ObservationIgnored let clock: any NtfyCore.Clock
  @ObservationIgnored let configChanges: @Sendable () -> AsyncStream<Void>
  @ObservationIgnored let calendar: Calendar
  @ObservationIgnored let recentLimit: Int
  @ObservationIgnored let log: @Sendable (String) -> Void
  @ObservationIgnored var handles: PipelineHandles?
  @ObservationIgnored private var lastRefresh: Task<Void, Never>?
  @ObservationIgnored private var tasks: [Task<Void, Never>] = []
  @ObservationIgnored private var pipelineTasks: [Task<Void, Never>] = []
  @ObservationIgnored private var expiry: Task<Void, Never>?
  @ObservationIgnored private var presentingExpiry: Task<Void, Never>?
  /// The last config that loaded; it stands in while the file is broken, as in delivery.
  @ObservationIgnored private var lastGoodConfig = Config()

  public init(
    source: any PipelineSource, meeting: any MeetingStateProviding, config: any ConfigStore,
    permissions: any NotificationPermissionProviding, clock: any NtfyCore.Clock,
    configChanges: @escaping @Sendable () -> AsyncStream<Void>,
    looks: (any LookRecording)? = nil,
    calendar: Calendar = .autoupdatingCurrent, recentLimit: Int = AppModel.defaultRecentLimit,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.source = source
    self.meeting = meeting
    self.config = config
    self.permissions = permissions
    self.clock = clock
    self.configChanges = configChanges
    self.looks = looks
    self.calendar = calendar
    self.recentLimit = recentLimit
    self.log = log
  }

  // MARK: Derived

  public var menuBarIcon: MenuBarIcon {
    if connection.isAlarming { return .attention }
    if isCutOff { return .offline }
    if pausedUntil != nil || meetingActive { return .paused }
    return news.exists ? .unread : .idle
  }

  /// The number of new open groups beside the bell, nil when there is none or another sign shows.
  public var badgeText: String? {
    menuBarIcon == .unread ? news.countText : nil
  }

  private var news: BellNews { BellNews(glance, after: lookedAt) }

  /// Notifications are held back and the end is not a time but "until I resume".
  public var isPausedIndefinitely: Bool { pausedUntil.map(PauseWindow.isIndefinite) ?? false }

  /// Notifications are held back because of a meeting: the override, or a detected meeting with
  /// the mode on.
  public var meetingActive: Bool { meetingReason != nil }

  /// Why, nil when no meeting holds notifications back. The override wins.
  public var meetingReason: MeetingReason? {
    meetingSettings.effectiveState(detected: detectedMeeting, at: clock.now()).reason
  }

  /// The meeting mode as last read from the config.
  public var meetingMode: MeetingMode { meetingSettings.mode }

  /// The end of the manual "I am presenting" override while it runs, nil when it is off.
  public var presentingUntil: Date? { meetingSettings.presentingUntil }

  /// The manual override is on.
  public var isPresentingOverride: Bool { presentingUntil != nil }

  // MARK: Lifecycle

  /// Subscribes first, then attaches, so a rebuild during startup is not missed. Idempotent.
  public func start() {
    guard tasks.isEmpty else { return }
    let rebuilds = source.rebuilds()
    let configs = configChanges()
    tasks = [
      Task {
        await attach()
        for await _ in rebuilds { await attach() }
      },
      Task {
        for await _ in configs {
          await refresh()
          scheduleGlance()
        }
      },
      Task { await refreshPermission() },
    ]
    let meetings = meeting.changes()
    tasks.append(
      Task {
        for await state in meetings { detectedMeeting = state }
      })
  }

  /// Stops following. The last values stay readable.
  public func stop() {
    for task in tasks + pipelineTasks { task.cancel() }
    tasks = []
    pipelineTasks = []
    expiry?.cancel()
    expiry = nil
    presentingExpiry?.cancel()
    presentingExpiry = nil
    pendingGlance?.cancel()
    pendingGlance = nil
    cutOff?.cancel()
    cutOff = nil
    lastRefresh = nil
    lastGlance = nil
  }

  /// Follows whatever pipeline `source` has now.
  private func attach() async {
    let next = await source.current()
    for task in pipelineTasks { task.cancel() }
    pipelineTasks = []
    handles = next
    guard let next else {
      glance = nil
      canReadAll = false
      connection =
        await source.historyFailure().map(ConnectionSummary.init(historyFailure:)) ?? .connecting
      return
    }
    if let supervisor = next.supervisor {
      pipelineTasks.append(
        Task {
          for await status in supervisor.status { connection = ConnectionSummary(status) }
        })
    } else if let server = await source.tokenNeeded() {
      connection = .needsAttention(reason: ConnectionSummary.reason(tokenFor: server))
    } else {
      connection = .notConfigured
    }
    let signals = next.changes.changes()
    pipelineTasks.append(
      Task {
        for await _ in signals {
          await refresh()
          scheduleGlance()
        }
      })
    await refresh()
    await loadGlance()
  }

  // MARK: Reading

  /// Re-reads the pause and the recent messages. Calls run one after the other, so
  /// a late result never overwrites a newer one, and a caller that awaits sees its own state.
  public func refresh() async {
    let previous = lastRefresh
    let run = Task {
      await previous?.value
      await reload()
    }
    lastRefresh = run
    await run.value
  }

  private func reload() async {
    let stored = await readConfig()
    let until = stored.pausedUntil.flatMap { $0 > clock.now() ? $0 : nil }
    pausedUntil = until
    scheduleExpiry(of: until)
    apply(stored.meeting)
    guard let inbox = handles?.inbox else { return }
    do throws(NtfyError) {
      let hidden = stored.hiddenFromAll
      let rows = try await inbox.entries(HistoryQuery(limit: recentLimit, excludingTopics: hidden))
      recent = rows.map(MessageRow.init)
      canReadAll = try await inbox.topics().contains { $0.unread > 0 && !hidden.contains($0.topic) }
    } catch {
      log("history not read: \(error)")
    }
  }

  /// Asks the system what notifications may do. Call it when the app becomes active and when
  /// the menu opens.
  public func refreshPermission() async {
    permission = await permissions.current()
  }

  private func readConfig() async -> Config {
    do throws(NtfyError) {
      lastGoodConfig = try await config.loadChecked()
    } catch {
      log("config not read, keeping the last good one: \(error)")
    }
    return lastGoodConfig
  }

  /// Re-reads when a timed pause ends, so the menu does not show a pause that is over.
  private func scheduleExpiry(of until: Date?) {
    expiry?.cancel()
    expiry = nil
    guard let until, !PauseWindow.isIndefinite(until) else { return }
    let wait = max(until.timeIntervalSince(clock.now()), 0)
    expiry = Task {
      do { try await clock.sleep(for: .seconds(wait)) } catch { return }
      await refresh()
    }
  }
}

extension AppModel {
  // MARK: Glance and looks

  /// The menu became key. What was new until now stays in the glance; the bell is cleared.
  public func menuOpened() async {
    let now = clock.now()
    glanceSince = await lastLook() ?? now.addingTimeInterval(-Glance.recent)
    await look(panel: true, at: now)
    if let digest = await source.current()?.digest { away = await digest.takeCalm() }
    await loadGlance()
    await noteOpened()
  }

  /// The History window became key.
  public func historyOpened() async {
    await look(panel: false, at: clock.now())
    await noteOpened()
  }

  /// Reads the glance now. Calls run one after the other, as in `refresh`.
  public func loadGlance() async {
    let previous = lastGlance
    let run = Task {
      await previous?.value
      await readGlance()
    }
    lastGlance = run
    await run.value
  }

  private func scheduleGlance() {
    guard pendingGlance == nil else { return }
    pendingGlance = Task {
      do { try await clock.sleep(for: Self.glanceDelay) } catch { return }
      pendingGlance = nil
      await loadGlance()
    }
  }

  private func readGlance() async {
    do throws(NtfyError) {
      if let next = try await glanceNow() { glance = next }
    } catch {
      log("glance not read: \(error)")
    }
  }

  /// The glance as the history has it now, nil without a history. A topic named in `including`
  /// is in it although it is hidden from "All messages".
  func glanceNow(including: String? = nil) async throws(NtfyError) -> Glance? {
    guard let inbox = handles?.inbox else { return nil }
    var config = await readConfig()
    // Hidden from "All messages" is left out of the menu bar as a muted topic is.
    for topic in config.hiddenFromAll where topic != including {
      config.updateTopic(topic) { $0.mute = true }
    }
    let now = clock.now()
    let looked = await lastLook()
    lookedAt = lookedAt ?? looked
    let since = glanceSince ?? looked ?? now.addingTimeInterval(-Glance.recent)
    lastGap = await looks?.lastGap()
    return try await Glance.load(inbox, config: config, since: since, now: now)
  }

  private func lastLook() async -> Date? {
    if let lookedAt { return lookedAt }
    return await looks?.lastLook()
  }

  private func look(panel: Bool, at now: Date) async {
    lookedAt = now
    await looks?.look(panel: panel)
  }

  /// A digest of what was missed may be due.
  private func noteOpened() async {
    await source.current()?.digest?.windowOpened()
  }

  /// Starts the clock on a lost connection. Only a connection, a sleep or a missing server resets
  /// it, so the retries in between do not.
  private func followConnection() {
    switch connection {
    case .connected, .sleeping, .notConfigured, .noTopics:
      cutOff?.cancel()
      cutOff = nil
      isCutOff = false
      lostAt = nil
    case .connecting, .retrying, .offline, .needsAttention, .historyUnavailable:
      guard cutOff == nil else { return }
      lostAt = clock.now()
      cutOff = Task {
        do { try await clock.sleep(for: Self.cutOffAfter) } catch { return }
        // A connection may have come between the end of the sleep and this line.
        guard !Task.isCancelled else { return }
        isCutOff = true
      }
    }
  }
}

extension AppModel {
  /// Takes over the meeting mode and the override, and arms the end of a timed override.
  private func apply(_ stored: MeetingSettings) {
    var settings = stored
    settings.presentingUntil = settings.presentingUntil.flatMap { $0 > clock.now() ? $0 : nil }
    meetingSettings = settings
    schedulePresentingExpiry(of: settings.presentingUntil)
  }

  private func schedulePresentingExpiry(of until: Date?) {
    presentingExpiry?.cancel()
    presentingExpiry = nil
    guard let until, !PauseWindow.isIndefinite(until) else { return }
    let wait = max(until.timeIntervalSince(clock.now()), 0)
    presentingExpiry = Task {
      do { try await clock.sleep(for: .seconds(wait)) } catch { return }
      await refresh()
    }
  }
}
