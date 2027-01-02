import BasaltCore
import NtfyAppLogic
import SwiftUI

/// The top of the content column: what is filtered while a filter is on, then the messages as a log
/// grouped by day, or what stands in for it. Up and down move the selection, Return goes to the message's text,
/// Escape clears the selection, Delete asks to remove it, 1 to 3 answer the shown question.
struct HistoryList: View {
  @Bindable var model: HistoryModel
  @Binding var deleting: HistoryDeletion?
  let focus: FocusState<HistoryFocus?>.Binding

  var body: some View {
    VStack(spacing: 0) {
      if let filtered = model.filterSummary {
        NoticeStrip(.neutral, filtered) {
          Button("Show all") { model.clearNarrowing() }
            .macTooltip(Tooltips.showAll)
        }
      }
      if model.digest != nil {
        NoticeStrip(.neutral, "Messages from the digest") {
          Button("Show all") { model.show(.all) }
            .macTooltip(Tooltips.showAll)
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
          .macTooltip(Tooltips.clearFilters)
      }
    } else if model.digest != nil {
      ContentUnavailableView("The digest's messages were deleted.", systemImage: "tray")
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
          let key = model.highlightedKey
          guard let row = model.groups.first(where: { $0.key == key }) else { return }
          // The table behind the list has its new height only after this layout pass.
          Task { @MainActor in proxy.scrollTo(row.id) }
        }
    }
  }

  private var rows: some View {
    List(selection: selection) {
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
          // Grouping can leave this on screen after a page: read on until it scrolls away.
          .task(id: model.rows.count) { await model.loadMore() }
      }
    }
    .listStyle(.inset)
    .accessibilityLabel("Messages")
    .focused(focus, equals: .list)
    .onDeleteCommand {
      guard let key = model.shownKey else { return }
      Task { deleting = await model.deletion(of: key) }
    }
    .onKeyPress(characters: CharacterSet(charactersIn: "123"), phases: .down) { press in
      guard press.modifiers.subtracting(.numericPad).isEmpty, let place = Int(press.characters),
        model.answerShownQuestion(place)
      else { return .ignored }
      return .handled
    }
    .onKeyPress(.return) {
      guard model.isDetailCurrent else { return .ignored }
      // Set in this key press, the focus stays on the list.
      Task { @MainActor in focus.wrappedValue = .message }
      return .handled
    }
    .onKeyPress(.escape) {
      guard model.selection != nil else { return .ignored }
      model.setSelection(nil)
      return .handled
    }
  }
}

/// The highlight is on the group that holds the selection; a click on it keeps that message.
extension HistoryList {
  private var selection: Binding<MessageKey?> {
    Binding(
      get: { model.highlightedKey },
      set: { if $0 != model.highlightedKey { model.setSelection($0) } })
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
