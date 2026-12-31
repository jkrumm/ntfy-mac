import Foundation
import NtfyCore
import Observation

/// What the History window shows and does: the topics with unread counts, the message log of the
/// selected topic (filtered, paged, grouped by day), the selected message in full, a composer
/// that publishes a new message, and the actions on a message.
///
/// Like `AppModel` it follows the running pipeline through `PipelineSource`: the history change
/// signal refreshes it, and it attaches again when a pipeline is built or torn down. A message
/// becomes read when it is selected; loading the list never does. Everything is plain values; the view reads the
/// properties and calls the actions, and owns the AppKit parts (save panel, Quick Look,
/// consuming `WindowRouter`).
@MainActor @Observable
public final class HistoryModel {
  public static let defaultPageSize = 50
  public static let defaultSearchDebounce: Duration = .milliseconds(300)

  // MARK: State

  /// Every topic with messages, newest first, with its unread count.
  public internal(set) var topics: [TopicSummary] = []
  /// Topics with an unacknowledged message that needs one, for the sidebar's marker.
  public internal(set) var urgentTopics: Set<String> = []
  /// The open groups of the last 24 hours; the number beside Open in the sidebar.
  public internal(set) var openCount = 0
  /// What `clear(_:)` would acknowledge, per topic.
  public internal(set) var clearableByTopic: [String: Int] = [:]
  /// What the user decided per topic (mute, minimum priority, emoji, hide from All messages), as
  /// last read from the config.
  public internal(set) var topicSettings: [String: TopicSettings] = [:]
  /// Why the last topic setting was not stored, until the view has shown it.
  public internal(set) var topicFailure: String?
  /// What the last action could not save, until one works or the view dismisses it.
  public internal(set) var actionFailure: String?
  /// The sender's actions that run or have run, by message and place.
  public internal(set) var actionStates: [ActionID: SenderActionState] = [:]
  /// The messages matching the filters, as far as loaded (`loadMore()` extends it).
  public internal(set) var rows: [MessageRow] = []
  /// `rows` as the list shows them: one per `MessageGroup`, newest first.
  public internal(set) var groups: [HistoryRow] = []
  /// `groups` by calendar day, newest first.
  public internal(set) var days: [DayGroup] = []
  /// The group of the message on screen, read whole.
  public internal(set) var shownGroup: HistoryRow?
  /// How many messages match the filters, loaded or not ("N results").
  public internal(set) var resultCount = 0
  /// The selected message, even when the filters hide it.
  public internal(set) var selection: MessageKey?
  /// The message on screen: the selected one, or the one before it until the selected one is read
  /// (see `isDetailCurrent`). nil without a selection or once the message is gone.
  public internal(set) var detail: MessageDetail?
  /// Why the selected message could not be read.
  public internal(set) var detailFailure: String?
  /// Reading the selected message takes long enough to say so.
  public internal(set) var showsDetailSpinner = false
  /// Fetch state of the attachments that were loaded, by message.
  public internal(set) var attachments: [MessageKey: AttachmentState] = [:]
  /// A pipeline (and so a history) is running. False while one is rebuilt or before the first.
  public private(set) var isAvailable = false
  /// Why there is no history, when it cannot be opened; nil while it is only starting.
  public private(set) var unavailableReason: String?
  /// Which priorities need an acknowledgement; follows the re-alert minimum in the config.
  public internal(set) var acknowledgePolicy = AcknowledgePolicy()

  // MARK: Filters

  /// nil shows every topic.
  public var selectedTopic: String? {
    didSet {
      guard selectedTopic != oldValue else { return }
      digest = nil
      filtersChanged()
    }
  }
  /// Free text over title and body. Applied after a pause in typing; the store sanitises it.
  public var searchText = "" {
    didSet {
      guard searchText != oldValue else { return }
      digest = nil
      searchChanged()
    }
  }
  /// Only messages at or above this priority; nil for all.
  public var minPriority: Priority? {
    didSet {
      guard minPriority != oldValue else { return }
      digest = nil
      filtersChanged()
    }
  }
  public var dateFilter = HistoryDateFilter.all {
    didSet {
      guard dateFilter != oldValue else { return }
      digest = nil
      filtersChanged()
    }
  }
  public var unreadOnly = false {
    didSet {
      guard unreadOnly != oldValue else { return }
      digest = nil
      filtersChanged()
    }
  }
  /// Only what is still open (the open and older groups of `Glance`), in every topic.
  /// A view of its own like the selected topic, so `isNarrowing` and `clearNarrowing()` leave it;
  /// use `show(_:)` to move between the views.
  public var openOnly = false {
    didSet {
      guard openOnly != oldValue else { return }
      digest = nil
      filtersChanged()
    }
  }

  /// The messages of a clicked digest: the list holds only these, of every topic. Any view or
  /// filter the user picks drops it.
  public internal(set) var digest: [MessageRef]? {
    didSet { if digest != oldValue { filtersChanged() } }
  }

  // MARK: Composer

  /// Where the composer gets its publisher. The app root sets it; without one a send fails with
  /// a message instead of doing nothing.
  @ObservationIgnored public var publisher: (any PublisherProviding)?
  public var composerPriority = Priority.default
  public internal(set) var composerState = ComposerState.idle
  /// The topic a new message goes to; nil follows the selected topic (see `openComposer()`).
  public var composerTopic: String? {
    didSet { if composerTopic != oldValue { clearComposerFailure() } }
  }
  /// The text of the new message. Editing it clears a failed send's error.
  public var draft = "" {
    didSet { if draft != oldValue { clearComposerFailure() } }
  }
  /// Topics from the subscription settings, which may not have a message yet.
  var configuredTopics: [String] = []

  // MARK: Derived

  public var hasMore: Bool { rows.count < resultCount }
  /// `detail` belongs to the selection; only then do its buttons and keys work.
  public var isDetailCurrent: Bool { selection != nil && detail?.key == selection }
  /// The message the buttons and keys of the detail act on.
  public var shownKey: MessageKey? { isDetailCurrent ? detail?.key : nil }
  /// Unread messages of "All messages": the topics hidden from it do not count.
  public var totalUnread: Int {
    topics.reduce(0) { $0 + (hiddenTopics.contains($1.topic) ? 0 : $1.unread) }
  }
  /// The topics "All messages" lists.
  public var shownInAll: [TopicSummary] { topics.filter { !hiddenTopics.contains($0.topic) } }
  /// The topics kept out of "All messages" (`TopicSettings.isHiddenFromAll`).
  public var hiddenTopics: Set<String> {
    Set(topicSettings.filter { $0.value.isHiddenFromAll }.keys)
  }

  // MARK: Collaborators

  @ObservationIgnored let source: any PipelineSource
  @ObservationIgnored let opener: any LinkOpening
  @ObservationIgnored let clock: any NtfyCore.Clock
  @ObservationIgnored let config: any ConfigStore
  @ObservationIgnored let calendar: Calendar
  @ObservationIgnored let configChanges: @Sendable () -> AsyncStream<Void>
  @ObservationIgnored let pageSize: Int
  @ObservationIgnored let searchDebounce: Duration
  @ObservationIgnored let log: @Sendable (String) -> Void
  @ObservationIgnored var handles: PipelineHandles?
  /// The list as read from the store, and the user's filters it was read with.
  @ObservationIgnored var loaded: [StoredMessage] = []
  @ObservationIgnored var loadedFilters: Filters?
  @ObservationIgnored var spinnerTask: Task<Void, Never>?
  @ObservationIgnored var attachmentTasks: [MessageKey: Task<Void, Never>] = [:]
  @ObservationIgnored private var lastRefresh: Task<Void, Never>?
  @ObservationIgnored private var searchTask: Task<Void, Never>?
  @ObservationIgnored private var tasks: [Task<Void, Never>] = []
  @ObservationIgnored private var pipelineTasks: [Task<Void, Never>] = []

  public init(
    source: any PipelineSource, opener: any LinkOpening, clock: any NtfyCore.Clock,
    config: any ConfigStore, calendar: Calendar = .autoupdatingCurrent,
    configChanges: @escaping @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } },
    pageSize: Int = HistoryModel.defaultPageSize,
    searchDebounce: Duration = HistoryModel.defaultSearchDebounce,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.source = source
    self.opener = opener
    self.clock = clock
    self.config = config
    self.calendar = calendar
    self.configChanges = configChanges
    self.pageSize = max(pageSize, 1)
    self.searchDebounce = searchDebounce
    self.log = log
  }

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
        for await _ in configs { await refresh() }
      },
    ]
  }

  /// The History window opened: a digest of what was missed may be due.
  public func noteOpened() async {
    await source.current()?.digest?.windowOpened()
  }

  /// Stops following and cancels pending work. The last values stay readable.
  public func stop() {
    for task in tasks + pipelineTasks { task.cancel() }
    tasks = []
    pipelineTasks = []
    searchTask?.cancel()
    searchTask = nil
    for key in Array(attachmentTasks.keys) { cancelAttachment(for: key) }
    lastRefresh = nil
    stopSpinner()
  }

  private func attach() async {
    let next = await source.current()
    for task in pipelineTasks { task.cancel() }
    pipelineTasks = []
    handles = next
    loadedFilters = nil
    isAvailable = next != nil
    unavailableReason =
      next == nil ? await source.historyFailure().map(ConnectionSummary.reason(forHistory:)) : nil
    guard let next else { return }
    let signals = next.changes.changes()
    pipelineTasks.append(
      Task {
        for await _ in signals { await refresh() }
      })
    await refresh()
    // A selection made while no history was there is still to be read.
    if let key = selection, !isDetailCurrent {
      await serialized { await $0.readSelection(key) }
    }
  }

  // MARK: Reading

  /// Re-reads the topics, what changed in the list and the selection. Calls run one after the
  /// other, so a late result never overwrites a newer one, and a caller that awaits sees its own
  /// state.
  public func refresh() async {
    await serialized { await $0.reload() }
  }

  /// Shows the next page of the list.
  public func loadMore() async {
    guard hasMore else { return }
    await serialized { await $0.appendPage() }
  }

  func serialized(_ work: @escaping @MainActor (HistoryModel) async -> Void) async {
    let previous = lastRefresh
    let run = Task {
      await previous?.value
      await work(self)
    }
    lastRefresh = run
    await run.value
  }

  // MARK: Filters

  var trimmedSearch: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

  func currentQuery(limit: Int, offset: Int = 0, until: Date? = nil) -> HistoryQuery {
    HistoryQuery(
      topic: selectedTopic, unreadOnly: unreadOnly,
      text: trimmedSearch.isEmpty ? nil : trimmedSearch,
      minPriority: minPriority, since: dateFilter.start(from: clock.now(), calendar: calendar),
      until: until, limit: limit, offset: offset,
      excludingTopics: scope == .all && digest == nil ? hiddenTopics : [], only: digest)
  }

  private func filtersChanged() {
    Task { await refresh() }
  }

  /// Typing waits for a pause on the injected clock; clearing the field applies at once.
  private func searchChanged() {
    searchTask?.cancel()
    let wait = trimmedSearch.isEmpty ? nil : searchDebounce
    searchTask = Task {
      if let wait {
        do { try await clock.sleep(for: wait) } catch { return }
      }
      await refresh()
    }
  }

  /// Drops every filter and the search text, so nothing hides a message.
  public func resetFilters() {
    searchTask?.cancel()
    searchTask = nil
    searchText = ""
    minPriority = nil
    dateFilter = .all
    unreadOnly = false
    openOnly = false
    selectedTopic = nil
    digest = nil
  }

  // MARK: Selection

  /// For a list's selection binding, which cannot await: starts `select` and returns.
  public func setSelection(_ key: MessageKey?) {
    Task { await select(key) }
  }

  /// Shows the message in the detail pane and marks it read. The message before it stays on screen
  /// until this one is read. Selecting nothing clears the pane; selecting a message that could not
  /// be read tries again.
  public func select(_ key: MessageKey?) async {
    guard key != selection || detailFailure != nil else { return }
    guard let key else {
      clearSelection()
      return
    }
    selection = key
    detailFailure = nil
    startSpinner()
    await serialized { await $0.readSelection(key) }
    guard selection == key, let shown = detail, shown.key == key, !shown.isRead else { return }
    await markRead(key)
  }

  /// The window was asked to show this message (a notification click through `WindowRouter`):
  /// every filter is dropped, its topic is selected and the message is selected, so it is in the
  /// list. The view takes the key from the router and calls this.
  public func apply(selection key: MessageKey) async {
    resetFilters()
    selectedTopic = key.topic
    await select(nil)
    await refresh()
    await select(key)
  }

  func clearSelection() {
    selection = nil
    detail = nil
    shownGroup = nil
    detailFailure = nil
    stopSpinner()
  }
}
