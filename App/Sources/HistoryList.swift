import BasaltUI
import NtfyAppLogic
import SwiftUI

/// The top of the content column: what is filtered while a filter is on, then the messages as a log
/// grouped by day, or what stands in for it. Up and down move the selection, Return opens the link, Escape clears the
/// selection, Delete asks to remove it.
struct HistoryList: View {
  @Bindable var model: HistoryModel
  @Binding var deleting: MessageKey?

  var body: some View {
    VStack(spacing: 0) {
      if let filtered = model.filterSummary {
        NoticeStrip(.neutral, filtered) {
          Button("Show all") { model.clearNarrowing() }
        }
      }
      if let failure = model.actionFailure {
        NoticeStrip(.warn, failure, dismiss: { model.clearActionFailure() })
      }
      content
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  @ViewBuilder private var content: some View {
    if let reason = model.unavailableReason {
      ContentUnavailableView {
        Label("Not receiving messages", systemImage: "exclamationmark.triangle")
      } description: {
        Text("\(reason). ntfy-mac keeps trying.")
      }
    } else if !model.isAvailable {
      ContentUnavailableView {
        Label("Starting…", systemImage: "hourglass")
      } description: {
        Text("The history is not available yet.")
      }
    } else if model.rows.isEmpty {
      empty
    } else {
      list
    }
  }

  @ViewBuilder private var empty: some View {
    if model.isNarrowing {
      ContentUnavailableView {
        Label("No messages match these filters", systemImage: "line.3.horizontal.decrease")
      } description: {
        Text("Widen the priority or date, or clear the search.")
      } actions: {
        Button("Clear") { model.clearNarrowing() }
      }
    } else if model.openOnly {
      ContentUnavailableView("Nothing needs you.", systemImage: "checkmark.circle")
    } else {
      ContentUnavailableView(
        "No messages yet", systemImage: "tray",
        description: Text("Messages you receive show up here."))
    }
  }

  private var list: some View {
    ScrollViewReader { proxy in
      rows
        // The message pane takes height from the list: keep the selected row in view. New messages
        // change no height, so they never scroll.
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in
          guard let row = model.rows.first(where: { $0.key == model.selection }) else { return }
          // The table behind the list has its new height only after this layout pass.
          Task { @MainActor in proxy.scrollTo(row.id) }
        }
    }
  }

  private var rows: some View {
    List(selection: Binding(get: { model.selection }, set: { model.setSelection($0) })) {
      ForEach(model.days) { group in
        Section {
          ForEach(group.rows) { row in
            HistoryRowView(model: model, row: row, showsTopic: model.selectedTopic == nil)
              .tag(row.key)
              .listRowInsets(EdgeInsets())
              .contextMenu { HistoryRowMenu(model: model, row: row, deleting: $deleting) }
          }
        } header: {
          HistoryDayHeader(group: group)
        }
      }
      if model.hasMore {
        ProgressView()
          .controlSize(.small)
          .frame(maxWidth: .infinity)
          .task { await model.loadMore() }
      }
    }
    .listStyle(.inset)
    .onDeleteCommand { deleting = model.shownKey }
    .onKeyPress(.return) {
      guard model.isDetailCurrent, model.detail?.clickURL != nil else { return .ignored }
      Task { _ = await model.openClickURL() }
      return .handled
    }
    .onKeyPress(.escape) {
      guard model.selection != nil else { return .ignored }
      model.setSelection(nil)
      return .handled
    }
  }
}

/// A slim day label: Today, Yesterday or the date.
private struct HistoryDayHeader: View {
  let group: DayGroup

  var body: some View {
    Text(verbatim: title)
      .font(.caption.weight(.semibold))
      .foregroundStyle(.secondary)
      .accessibilityAddTraits(.isHeader)
  }

  private var title: String {
    switch group.label(now: Date(), calendar: .current) {
    case .today: "Today"
    case .yesterday: "Yesterday"
    case .date(let day, let includesYear):
      day.formatted(
        includesYear
          ? .dateTime.weekday(.abbreviated).day().month(.abbreviated).year()
          : .dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
  }
}
