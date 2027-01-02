import NtfyAppLogic
import SwiftUI

/// One group in the log: the title (bold while something in it is unread) with how often and when
/// last, up to two lines of the newest text, and the topic. A marker says high and urgent, a dot
/// unread, a check that all of it is done.
struct HistoryRowView: View {
  let model: HistoryModel
  let row: HistoryRow
  /// The "All messages" log says which topic each message belongs to.
  let showsTopic: Bool
  @State private var hovering = false

  var body: some View {
    HStack(alignment: .top, spacing: 6) {
      UnreadDot(isRead: row.isRead)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 4) {
          if row.isUrgent { PriorityMarker(priority: row.priority).font(.caption) }
          Text(verbatim: row.title)
            .fontWeight(row.isRead ? .regular : .semibold)
            .lineLimit(1)
          if row.count > 1 {
            Text(verbatim: "×\(row.count)")
              .foregroundStyle(.secondary)
              .monospacedDigit()
              .fixedSize()
          }
          Spacer(minLength: 6)
          if row.isAcknowledged {
            Image(systemName: "checkmark")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.secondary)
              .macTooltip(Tooltips.acknowledged)
              .accessibilityLabel("Done")
          }
          rowTime
        }
        if let outage = row.outageText(now: Date()) {
          Text(verbatim: outage)
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        preview
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(2)
        if showsTopic {
          Text(verbatim: topicLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
    }
    .padding(.vertical, 5)
    .padding(.leading, 8)
    .padding(.trailing, 10)
    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    .background(hovering ? Color.primary.opacity(0.06) : Color.clear)
    .contentShape(Rectangle())
    .onHover { hovering = $0 }
    .accessibilityElement(children: .combine)
  }

  /// The topic name, after its emoji when it has one, so "All messages" reads as an overview.
  private var topicLabel: String {
    [model.emoji(for: row.topic), row.topic].compactMap { $0 }.joined(separator: " ")
  }

  @ViewBuilder private var preview: some View {
    if row.newest.preview.isEmpty {
      EmptyView()
    } else if row.newest.isMarkdown {
      Text(MessageBodyRenderer.render(row.newest.preview))
    } else {
      Text(verbatim: row.newest.preview)
    }
  }

  /// "4m ago" within the hour, the clock time after that; the day header carries the date.
  private var rowTime: some View {
    Group {
      if Date().timeIntervalSince(row.time) < 3600 {
        Text(row.time, format: .relative(presentation: .numeric, unitsStyle: .narrow))
      } else {
        Text(row.time.formatted(date: .omitted, time: .shortened))
      }
    }
    .font(.caption)
    .foregroundStyle(.secondary)
    .monospacedDigit()
    .lineLimit(1)
    .fixedSize()
  }
}

/// The dot of an unread row. A view of its own: the list says only to a row's content that it is
/// selected, and the accent is the selection's own colour.
private struct UnreadDot: View {
  let isRead: Bool
  @Environment(\.backgroundProminence) private var prominence

  var body: some View {
    Circle()
      .fill(
        prominence == .increased
          ? AnyShapeStyle(Color.onSelection) : AnyShapeStyle(Color.accentColor)
      )
      .opacity(isRead ? 0 : 1)
      .frame(width: 7, height: 7)
      .padding(.top, 5)
      .accessibilityLabel(isRead ? "" : "Unread")
  }
}

/// Right-click on a row: copy what the newest message says, copy or open its link, then what can
/// be done to the group.
struct HistoryRowMenu: View {
  let model: HistoryModel
  let row: HistoryRow
  @Binding var deleting: HistoryDeletion?

  var body: some View {
    Button("Copy") { HistoryClipboard.copy(row.newest.copyText) }
    if let url = row.newest.clickURL {
      Button("Copy Link") { HistoryClipboard.copy(url.absoluteString) }
      Button("Open Link") { Task { _ = await model.open(url) } }
    }
    Divider()
    if model.canDone(row) {
      Button("Done") { Task { await model.done(row.key) } }
    }
    Button(row.isRead ? "Mark Unread" : "Mark Read") {
      Task { await model.setRead(!row.isRead, groupOf: row.key) }
    }
    Menu("Remind Me") {
      ForEach(RemindChoice.allCases, id: \.self) { choice in
        Button(choice.title) { Task { await model.remind(choice, row.key) } }
      }
    }
    Divider()
    Button("Delete…", role: .destructive) {
      Task { deleting = await model.deletion(of: row.key) }
    }
  }
}
