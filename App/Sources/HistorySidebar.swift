import BasaltCore
import NtfyAppLogic
import NtfyCore
import SwiftUI

/// The views: what is still open, "All messages", and one compact row per topic, newest activity
/// first. Muted topics are folded away below them.
struct HistorySidebar: View {
  private enum Item: Hashable {
    case open
    case all
    case topic(String)
  }

  @Bindable var model: HistoryModel
  let windows: WindowRouter
  @Bindable var state: HistoryWindowState
  let focus: FocusState<HistoryFocus?>.Binding
  @State private var showsMuted = false

  private struct EmojiTarget: Identifiable {
    let topic: String
    var id: String { topic }
  }

  var body: some View {
    List(selection: selection) {
      row("Open", symbol: "exclamationmark.circle", unread: model.openCount, badge: "open")
        .tag(Item.open)
        .contextMenu { menu(.open) }
      row("All messages", symbol: "tray.full", unread: model.totalUnread)
        .tag(Item.all)
        .contextMenu { menu(.all) }
      if !heard.isEmpty {
        Section("Topics") {
          ForEach(heard, id: \.topic) { summary in
            row(
              summary.topic, symbol: "number", emoji: model.emoji(for: summary.topic),
              unread: summary.unread,
              urgent: model.urgentTopics.contains(summary.topic)
            )
            .tag(Item.topic(summary.topic))
            .contextMenu { menu(.topic(summary.topic)) }
          }
        }
      }
      if !muted.isEmpty {
        Section("Muted", isExpanded: $showsMuted) {
          ForEach(muted, id: \.topic) { summary in
            row(summary.topic, symbol: "number", emoji: model.emoji(for: summary.topic))
              .tag(Item.topic(summary.topic))
              .contextMenu { menu(.topic(summary.topic)) }
          }
        }
      }
    }
    .listStyle(.sidebar)
    .focused(focus, equals: .sidebar)
    .confirmationDialog(
      state.deletingAll.map(prompt) ?? "",
      isPresented: Binding(
        get: { state.deletingAll != nil }, set: { if !$0 { state.deletingAll = nil } }),
      titleVisibility: .visible
    ) {
      Button("Delete All Messages", role: .destructive) {
        if let scope = state.deletingAll { Task { await delete(scope) } }
        state.deletingAll = nil
      }
    } message: {
      Text("This cannot be undone.")
    }
    .sheet(item: emojiTarget) { target in
      TopicEmojiSheet(model: model, topic: target.topic)
    }
  }

  private var heard: [TopicSummary] {
    model.topics.filter { !model.settings(for: $0.topic).mute }
  }

  private var muted: [TopicSummary] {
    model.topics.filter { model.settings(for: $0.topic).mute }
  }

  /// Symbol (or the topic's emoji) and name on the left; an urgent marker and the unread count on
  /// the right.
  private func row(
    _ title: String, symbol: String, emoji: String? = nil, unread: Int = 0, urgent: Bool = false,
    badge: String = "unread"
  ) -> some View {
    HStack(spacing: 6) {
      if let emoji {
        Text(verbatim: emoji)
          .font(.caption)
          .frame(width: 14)
          .accessibilityHidden(true)
      } else {
        Image(systemName: symbol)
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(width: 14)
          .accessibilityHidden(true)
      }
      Text(verbatim: title)
        .fontWeight(unread > 0 ? .semibold : .regular)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: 4)
      if urgent {
        Image(systemName: "exclamationmark.circle.fill")
          .font(.caption)
          .foregroundStyle(Theme.Status.bad)
          .macTooltip(Tooltips.urgentWaiting)
          .accessibilityLabel("Urgent message waiting")
      }
      if unread > 0 {
        Text("\(unread)")
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(.secondary)
          .accessibilityLabel("\(unread) \(badge)")
      }
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private func menu(_ item: Item) -> some View {
    Group {
      if let topic = name(item) { topicSettingsMenu(topic) }
      Button("Done All") { Task { await model.clear(scope(of: item)) } }
        .disabled(!model.canClear(scope(of: item)))
      Button("Read All") { Task { await model.readAll(scope(of: item)) } }
        .disabled(!model.canRead(scope(of: item)))
      if item != .open {
        Divider()
        Button("Delete All Messages…", role: .destructive) { state.deletingAll = scope(of: item) }
      }
    }
  }

  /// Mute, show in All messages, minimum priority, emoji and the Settings window, for one topic.
  @ViewBuilder private func topicSettingsMenu(_ topic: String) -> some View {
    let settings = model.settings(for: topic)
    Toggle(
      "Mute",
      isOn: Binding(
        get: { settings.mute },
        set: { value in Task { await model.setMute(value, topic: topic) } }))
    // A menu entry takes no tooltip: while it is off, a second line says why.
    Toggle(
      isOn: Binding(
        get: { !settings.isHiddenFromAll },
        set: { value in Task { await model.setHideFromAll(!value, topic: topic) } })
    ) {
      Text("Show in All Messages")
      if settings.mute { Text("Muted topics stay out") }
    }
    .disabled(settings.mute)
    Menu("Minimum Priority") {
      Picker(
        "Minimum Priority",
        selection: Binding(
          get: { settings.minPriority ?? 0 },
          set: { value in
            Task { await model.setMinPriority(value == 0 ? nil : value, topic: topic) }
          })
      ) {
        Text("None").tag(0)
        ForEach(SettingsModel.priorities, id: \.self) { value in
          Text(SettingsModel.priorityTitle(value)).tag(value)
        }
      }
      .pickerStyle(.inline)
    }
    Button("Set Emoji…") { state.emojiTopic = topic }
    Button("Topic Settings…") { windows.showSettings(section: .topics) }
    Divider()
  }

  private func scope(of item: Item) -> HistoryModel.Scope {
    switch item {
    case .open: .open
    case .all: .all
    case .topic(let topic): .topic(topic)
    }
  }

  private var selection: Binding<Item?> {
    Binding(
      get: {
        switch model.scope {
        case .open: .open
        case .all: .all
        case .topic(let topic): .topic(topic)
        }
      },
      set: { item in
        switch item {
        case .open: model.show(.open)
        case .all: model.show(.all)
        case .topic(let topic): model.show(.topic(topic))
        case nil: break
        }
      })
  }

  /// The topic of a row; nil for the views that span topics.
  private func name(_ item: Item) -> String? {
    if case .topic(let name) = item { name } else { nil }
  }

  private var emojiTarget: Binding<EmojiTarget?> {
    Binding(
      get: { state.emojiTopic.map { EmojiTarget(topic: $0) } },
      set: { state.emojiTopic = $0?.topic })
  }

  private func prompt(_ scope: HistoryModel.Scope) -> String {
    if case .topic(let topic) = scope { return "Delete all messages in \(topic)?" }
    return "Delete all messages listed in All messages?"
  }

  private func delete(_ scope: HistoryModel.Scope) async {
    if case .topic(let topic) = scope {
      await model.deleteAll(topic: topic)
      return
    }
    for summary in model.shownInAll { await model.deleteAll(topic: summary.topic) }
  }
}
