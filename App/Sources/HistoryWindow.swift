import AppKit
import NtfyAppLogic
import NtfyCore
import SwiftUI

/// The History window, a notification log: topics on the left, the messages of the selected one
/// on the right, the selected message in full below them. The model is
/// built by the app delegate; the window runs it while it is open.
struct HistoryWindow: View {
  @Bindable var model: HistoryModel
  let windows: WindowRouter
  @State private var state: HistoryWindowState
  @FocusState private var focus: HistoryFocus?

  init(model: HistoryModel, windows: WindowRouter, state: HistoryWindowState? = nil) {
    self.model = model
    self.windows = windows
    _state = State(initialValue: state ?? HistoryWindowState())
  }

  var body: some View {
    NavigationSplitView {
      HistorySidebar(model: model, windows: windows, state: state, focus: $focus)
        .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 230)
    } detail: {
      HistoryPaneSplit(showsBottom: model.selection != nil) {
        HistoryList(model: model, deleting: $state.deleting, focus: $focus)
      } bottom: {
        detail
      }
    }
    .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search messages")
    .searchFocused($focus, equals: .search)
    .toolbar { HistoryToolbar(model: model, state: state) }
    .navigationTitle(model.scopeTitle)
    .navigationSubtitle(model.resultCountTitle)
    .focusedSceneValue(\.historyExport, HistoryExportAction(run: export))
    .focusedSceneValue(\.historyCommands, HistoryCommandTarget(model: model, state: state))
    // Escape in the search field clears it and takes the field's focus with it: the first Escape
    // goes back into the field, the second gives the list the keyboard.
    .onChange(of: model.searchText) { old, new in
      state.clearedSearch = new.isEmpty && !old.isEmpty && focus == .search
      // An Escape that empties the field drops the focus at once; a Backspace does not.
      if state.clearedSearch { Task { @MainActor in state.clearedSearch = false } }
    }
    .onChange(of: focus) { old, new in
      if old == .search, new == nil, !state.isCovered {
        focus = state.clearedSearch ? .search : .list
        state.clearedSearch = false
      }
      state.moved(to: focus)
    }
    .onChange(of: state.requestedFocus) {
      guard let place = state.requestedFocus else { return }
      focus = place
      state.requestedFocus = nil
    }
    .frame(
      minWidth: CGFloat(AppWindow.history.minimumSize.width),
      minHeight: CGFloat(AppWindow.history.minimumSize.height)
    )
    .fileQuickLook($state.quickLook)
    .environment(\.openURL, OpenURLAction(handler: Self.open))
    .confirmationDialog(
      state.deleting?.question ?? "",
      isPresented: Binding(
        get: { state.deleting != nil }, set: { if !$0 { state.deleting = nil } }),
      titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) {
        if let deletion = state.deleting { Task { await model.delete(deletion) } }
        state.deleting = nil
      }
    } message: {
      Text("This cannot be undone.")
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { state.notice != nil }, set: { if !$0 { state.notice = nil } })
    ) {
      Button("OK") { state.notice = nil }
    } message: {
      Text(verbatim: state.notice ?? "")
    }
    .onAppear {
      if model.publisher == nil { model.publisher = ConfiguredPublisherProvider.live() }
      model.opened()
      model.start()
      Task { await model.noteOpened() }
      applyPendingSelection()
    }
    .onDisappear { model.stop() }
    .onChange(of: windows.pendingSelection) { applyPendingSelection() }
    .onChange(of: windows.pendingDigest) { applyPendingSelection() }
    .onChange(of: model.isAvailable) { applyPendingSelection() }
    .onChange(of: model.topicFailure, initial: true) {
      guard let failure = model.topicFailure else { return }
      state.notice = failure
      model.clearTopicFailure()
    }
  }

  /// The selected message. The one before it stays, out of reach, until the selected one is read.
  /// Return in the list puts the keyboard on the pane, never on one of the sender's buttons.
  private var detail: some View {
    ZStack {
      if let failure = model.detailFailure {
        ContentUnavailableView {
          Label("Could not open this message", systemImage: "exclamationmark.triangle")
        } description: {
          Text(verbatim: failure)
        } actions: {
          Button("Try Again") { model.setSelection(model.selection) }
            .macTooltip(Tooltips.retryMessage)
        }
      } else if let shown = model.detail, let group = model.shownGroup {
        HistoryDetail(
          model: model, detail: shown, group: group, state: state, quickLook: $state.quickLook,
          deleting: $state.deleting, report: { state.notice = $0 }
        )
        .id(shown.key)
        .allowsHitTesting(model.isDetailCurrent)
        .disabled(model.showsDetailSpinner)
      }
      if model.showsDetailSpinner {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .focusable(interactions: .edit)
    .focused($focus, equals: .message)
    .onKeyPress(.escape) {
      focus = .list
      return .handled
    }
  }

  /// Applies the router's selection or digest once the history is readable, and clears it.
  private func applyPendingSelection() {
    guard model.isAvailable else { return }
    if let messages = windows.takeDigest() {
      Task { await model.apply(digest: messages) }
    } else if let key = windows.takeSelection() {
      Task { await model.apply(selection: key) }
    }
  }

  private func export(_ format: ExportFormat) {
    Task {
      do {
        guard let result = try await model.export(format) else {
          state.notice = "There are no messages to export for the current filters."
          return
        }
        state.saving = true
        defer { state.saving = false }
        try await HistoryFiles.save(result)
      } catch {
        state.notice = "The export failed: \(error.localizedDescription)"
      }
    }
  }

  /// Only http, https and mailto links open, and they open in the default app.
  private static func open(_ url: URL) -> OpenURLAction.Result {
    guard let allowed = URLPolicy.openable(url) else { return .discarded }
    NSWorkspace.shared.open(allowed)
    return .handled
  }
}
