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
  @State private var deleting: HistoryDeletion?
  @State private var quickLook: URL?
  @State private var notice: String?

  var body: some View {
    NavigationSplitView {
      HistorySidebar(model: model, windows: windows)
        .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 230)
    } detail: {
      HistoryPaneSplit(showsBottom: model.selection != nil) {
        HistoryList(model: model, deleting: $deleting)
      } bottom: {
        detail
      }
    }
    .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search messages")
    .toolbar { HistoryToolbar(model: model) }
    .navigationTitle(model.scopeTitle)
    .navigationSubtitle(model.resultCountTitle)
    .focusedSceneValue(\.historyExport, HistoryExportAction(run: export))
    .frame(
      minWidth: CGFloat(AppWindow.history.minimumSize.width),
      minHeight: CGFloat(AppWindow.history.minimumSize.height)
    )
    .fileQuickLook($quickLook)
    .environment(\.openURL, OpenURLAction(handler: Self.open))
    .confirmationDialog(
      deleting?.question ?? "",
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) {
        if let deletion = deleting { Task { await model.delete(deletion) } }
        deleting = nil
      }
    } message: {
      Text("This cannot be undone.")
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })
    ) {
      Button("OK") { notice = nil }
    } message: {
      Text(verbatim: notice ?? "")
    }
    .onAppear {
      if model.publisher == nil { model.publisher = ConfiguredPublisherProvider.live() }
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
      notice = failure
      model.clearTopicFailure()
    }
  }

  /// The selected message. The one before it stays, out of reach, until the selected one is read.
  private var detail: some View {
    ZStack {
      if let failure = model.detailFailure {
        ContentUnavailableView {
          Label("Could not open this message", systemImage: "exclamationmark.triangle")
        } description: {
          Text(verbatim: failure)
        } actions: {
          Button("Try Again") { model.setSelection(model.selection) }
        }
      } else if let shown = model.detail, let group = model.shownGroup {
        HistoryDetail(
          model: model, detail: shown, group: group, quickLook: $quickLook, deleting: $deleting,
          report: { notice = $0 }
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
          notice = "There are no messages to export for the current filters."
          return
        }
        try await HistoryFiles.save(result)
      } catch {
        notice = "The export failed: \(error.localizedDescription)"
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
