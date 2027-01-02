import BasaltCore
import NtfyAppLogic
import NtfyCore
import SwiftUI

/// The window toolbar: the filter button and a new message. A click on Filter shows unread only,
/// its menu holds priority and date. Search is `.searchable` on the window; export is in the File
/// menu.
struct HistoryToolbar: ToolbarContent {
  @Bindable var model: HistoryModel
  @Bindable var state: HistoryWindowState

  var body: some ToolbarContent {
    ToolbarItemGroup {
      Button {
        Task { await model.clear(model.scope) }
      } label: {
        Label("Done All", systemImage: "checkmark.circle")
      }
      .disabled(!model.canClear(model.scope))
      .macTooltip(Tooltips.doneAll(enabled: model.canClear(model.scope)))

      Button {
        Task { await model.readAll(model.scope) }
      } label: {
        Label("Read All", systemImage: "envelope.open")
      }
      .disabled(!model.canRead(model.scope))
      .macTooltip(Tooltips.readAll(enabled: model.canRead(model.scope)))

      Menu {
        Picker("Priority", selection: $model.minPriority) {
          Text("Any priority").tag(Priority?.none)
          ForEach([Priority.max, .high, .default, .low], id: \.self) { level in
            Text(Self.menuTitle(level)).tag(Priority?.some(level))
          }
        }
        .pickerStyle(.inline)
        Picker("Date", selection: $model.dateFilter) {
          ForEach(HistoryDateFilter.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
      } label: {
        Label(
          "Filter",
          systemImage: model.filterSummary == nil
            ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
      } primaryAction: {
        model.unreadOnly.toggle()
      }
      .macTooltip(Tooltips.filter)

      Button {
        model.openComposer()
        state.composing = true
      } label: {
        Label("New Message…", systemImage: "square.and.pencil")
      }
      .macTooltip(Tooltips.newMessage)
      .popover(isPresented: $state.composing, arrowEdge: .bottom) {
        HistoryNewMessage(model: model) { state.composing = false }
      }
    }
  }

  private static func menuTitle(_ level: Priority) -> String {
    level == .max ? "Urgent only (5)" : "\(level.name) and up (\(level.rawValue)+)"
  }
}
