#if SNAPSHOT_HARNESS
  import AppKit
  import BasaltCore
  import NtfyAppLogic
  import NtfyCore
  import SwiftUI

  /// Maps a plan entry to the real view over the snapshot world, and drives the world into the
  /// state the entry names.
  @MainActor
  enum SnapshotViews {
    static func content(
      for target: SnapshotSpec.Target, world: SnapshotWorld, history: HistoryWindowState? = nil
    ) -> AnyView {
      switch target {
      case .popover(let scenario):
        AnyView(
          MenuBarContent(
            model: world.app, windows: world.windows, coordinator: world.coordinator,
            updates: UpdateMenuModel(), initialSelection: selection(scenario, world: world)
          )
          .overlay(alignment: .topTrailing) { tooltip(for: scenario) }
          .background(Color(nsColor: .windowBackgroundColor))
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
      case .history(let scenario):
        AnyView(
          HistoryWindow(
            model: world.history, windows: world.windows,
            state: history ?? state(for: scenario)
          )
          .overlay(alignment: .topTrailing) { newMessage(for: scenario, world: world) })
      case .settings(let section):
        AnyView(SettingsWindow(model: world.settings, section: section))
      case .settingsTenTopics:
        AnyView(SettingsWindow(model: world.settings, section: .topics))
      case .settingsPublicTopics:
        AnyView(SettingsWindow(model: world.settings, section: .server))
      case .onboarding:
        AnyView(OnboardingWindow(model: world.onboarding))
      }
    }

    /// Under the Done All button, where the pointer would bring it up.
    @ViewBuilder private static func tooltip(for scenario: PopoverScenario) -> some View {
      if scenario == .tooltip {
        MacTooltipView(Tooltips.doneAll(enabled: true))
          .padding(.top, 40)
          .padding(.trailing, 8)
      }
    }

    /// A window's state that keeps nothing.
    private static func state(for scenario: HistoryScenario) -> HistoryWindowState {
      let state = HistoryWindowState(defaults: nil)
      if scenario == .largest { state.textSize = .largest }
      return state
    }

    /// The second row picked with the arrow keys, or the pause options opened with P.
    private static func selection(_ scenario: PopoverScenario, world: SnapshotWorld)
      -> PanelSelection
    {
      var selection = PanelSelection()
      let rows = world.app.panel?.rows.map(\.id) ?? []
      let keys: [PanelKey] =
        switch scenario {
        case .chosen: [.arrowDown, .arrowDown]
        case .options: [.pause]
        case .question: [.arrowDown]
        default: []
        }
      for key in keys { _ = selection.press(key, rows: rows, updates: false) }
      return selection
    }

    /// History opens on Open; the states of the plan, and what they pick, start from All messages.
    /// Every host calls this once the view is on screen.
    static func startFromAll(_ target: SnapshotSpec.Target, world: SnapshotWorld) {
      if target.window == .history { world.history.show(.all) }
    }

    /// Runs once the view is on screen (the windows reset themselves when they appear).
    static func prepare(_ target: SnapshotSpec.Target, world: SnapshotWorld) async {
      switch target {
      case .popover, .settings, .settingsTenTopics, .settingsPublicTopics:
        await world.app.refreshPermission()
      case .history(let scenario):
        // The failure sits over the same selection as `selected`.
        let failed = scenario == .actionFailed
        await prepareHistory(failed ? .selected : scenario, world: world)
        if scenario == .senderActions { await runSenderActions(world.history) }
        if scenario == .answered { await answerQuestion(world.history) }
        if failed { world.history.noteFailure("Not deleted", .storage("disk full")) }
      case .onboarding(let scenario):
        await prepareOnboarding(scenario, model: world.onboarding)
      }
    }

    private static func prepareOnboarding(
      _ scenario: OnboardingScenario, model: OnboardingModel
    ) async {
      if scenario == .publicTopics {
        model.signIn = .publicTopics
        model.publicTopicText = "builds"
        return
      }
      model.urlText = "ntfy.example.com"
      model.tokenText = "tk_snapshot"
      if scenario == .connectFailed { await model.connect() }
      guard scenario.step == .see else { return }
      await model.connect()
      guard [.arrived, .refused, .denied].contains(scenario) else { return }
      // The snapshot publisher answers with the id of this topic's seeded message.
      model.selectedTopic = "alerts"
      for _ in 0..<50 where !model.canSend {
        try? await Task.sleep(for: .milliseconds(50))
      }
      await model.send()
    }

    /// A popover is a window of its own, which the offscreen drawing cannot see: the real form is
    /// laid over the window where the toolbar button would put it.
    @ViewBuilder
    private static func newMessage(for scenario: HistoryScenario, world: SnapshotWorld)
      -> some View
    {
      if [.newMessage, .sending, .failed].contains(scenario) {
        HistoryNewMessage(model: world.history) {}
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator))
          .shadow(radius: 12, y: 4)
          .padding(.top, 6)
          .padding(.trailing, 70)
      }
    }

    private static func prepareHistory(_ scenario: HistoryScenario, world: SnapshotWorld) async {
      let model = world.history
      switch scenario {
      case .selected:
        model.selectedTopic = "alerts"
        await model.select(MessageKey(topic: "alerts", id: "al-1"))
        await loadAttachment(of: MessageKey(topic: "alerts", id: "al-1"), model: model)
      case .acknowledged:
        let key = MessageKey(topic: "alerts", id: "al-1")
        model.selectedTopic = "alerts"
        await model.select(key)
        await model.acknowledge(key)
        await loadAttachment(of: key, model: model)
      case .open:
        model.show(.open)
        await model.select(MessageKey(topic: "alerts", id: "al-1"))
        await loadAttachment(of: MessageKey(topic: "alerts", id: "al-1"), model: model)
      case .nothingOpen:
        await model.acknowledge(MessageKey(topic: "alerts", id: "al-1"))
        await model.acknowledge(MessageKey(topic: "alerts", id: "al-2"))
        model.show(.open)
        await model.refresh()
      case .all, .empty, .unavailable, .actionFailed, .senderActions, .answered:
        break
      case .filtered:
        model.minPriority = .high
        model.dateFilter = .week
        model.unreadOnly = true
        await model.refresh()
      case .digest:
        await model.apply(digest: [
          MessageRef(topic: "alerts", id: "al-1"), MessageRef(topic: "alerts", id: "al-2"),
          MessageRef(topic: "ci", id: "ci-1"), MessageRef(topic: "home", id: "ho-1"),
        ])
      case .long, .busy, .formatted, .largest, .oneLine:
        await select(scenario, model: model)
      case .noMatch:
        model.minPriority = .max
        model.dateFilter = .today
        model.unreadOnly = true
        model.selectedTopic = "home"
        await model.refresh()
      case .newMessage, .sending, .failed:
        await compose(scenario, model: model)
      }
    }

    /// One message picked by its key. `busy` picks an older member of the burst: its row stays
    /// highlighted, the pane lists times.
    private static func select(_ scenario: HistoryScenario, model: HistoryModel) async {
      let key =
        switch scenario {
        case .long: MessageKey(topic: "home", id: "ho-4")
        case .busy: MessageKey(topic: "builds", id: "bld-20")
        case .oneLine: MessageKey(topic: "ci", id: "ci-1")
        default: MessageKey(topic: "home", id: "fmt-1")
        }
      model.selectedTopic = scenario == .busy ? nil : key.topic
      await model.select(key)
    }

    /// The question of `asked`, answered with its first option and still selected.
    private static func answerQuestion(_ model: HistoryModel) async {
      let key = MessageKey(topic: Question.topic, id: "ask-1")
      model.selectedTopic = key.topic
      await model.select(key)
      await model.perform(actionAt: 0, of: key)
    }

    /// The New message popover with a draft, and for `sending` and `failed` a send under way.
    private static func compose(_ scenario: HistoryScenario, model: HistoryModel) async {
      model.selectedTopic = "ci"
      model.openComposer()
      if scenario == .newMessage {
        model.draft = "Deploy finished, please check the staging build"
        return
      }
      model.composerPriority = .high
      model.draft = "Deploy finished, please check the staging build"
      // The sending state never ends (the publisher hangs), so the send is not awaited.
      Task { await model.send() }
      try? await Task.sleep(for: .milliseconds(300))
    }

    /// One action done and one that never answers, so its button stays running.
    private static func runSenderActions(_ model: HistoryModel) async {
      let key = MessageKey(topic: "alerts", id: "al-2")
      model.selectedTopic = "alerts"
      await model.select(key)
      await model.perform(actionAt: 1, of: key)
      Task { await model.perform(actionAt: 2, of: key) }
      await Task.yield()
    }

    private static func loadAttachment(of key: MessageKey, model: HistoryModel) async {
      model.loadAttachment(for: key)
      for _ in 0..<50 {
        if case .ready = model.attachmentState(for: key) { break }
        try? await Task.sleep(for: .milliseconds(50))
      }
    }
  }
#endif
