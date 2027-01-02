import BasaltCore
import NtfyAppLogic
import NtfyCore
import SwiftUI

/// One table line per topic, and below it the field that adds one.
struct SettingsTopicsSection: View {
  @Bindable var model: SettingsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      table
      Divider()
      addTopic
    }
    .task { await model.reloadServerTopics() }
  }

  private var table: some View {
    Table(model.topicRows) {
      TableColumn("Topic") { row in
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: row.name)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(row.name)
          Text(origin(row)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
          if let script = row.settings.run {
            Text(verbatim: "Runs \(script)")
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
              .help("\(script)\n\(settingCommandHint(.topicRun))")
          }
        }
      }
      .width(min: 110, ideal: 200)
      TableColumn("Notify me about") { row in
        Picker("Notify me about", selection: notify(row)) {
          ForEach(TopicNotify.allCases, id: \.self) { choice in
            Text(choice.title).tag(choice)
          }
        }
        .labelsHidden()
        .macTooltip(Tooltips.setting(row.settings.mute ? .topicMute : .topicMinPriority))
      }
      .width(150)
      TableColumn("In All") { row in
        Toggle("In All messages", isOn: inAll(row))
          .labelsHidden()
          .disabled(row.settings.mute)
          .macTooltip(
            Tooltips.setting(
              .topicHideFromAll,
              disabledBecause: row.settings.mute
                ? "A topic that notifies about nothing stays out of All messages." : nil))
      }
      .width(40)
      TableColumn("Emoji") { row in
        EmojiField(model: model, row: row)
      }
      .width(44)
      TableColumn("") { row in
        if row.isLocal {
          Button {
            Task { await model.unsubscribe(row.name) }
          } label: {
            Label("Remove \(row.name)", systemImage: "minus.circle")
              .labelStyle(.iconOnly)
          }
          .buttonStyle(.borderless)
          .macTooltip(Tooltips.setting(.topicUnsubscribe))
        }
      }
      .width(20)
    }
    .overlay {
      if model.topicRows.isEmpty {
        Text("No topics yet").foregroundStyle(.secondary)
      }
    }
  }

  private var addTopic: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        TextField(
          settingLabel(.topicSubscribe), text: $model.newTopicText, prompt: Text("Topic name")
        )
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
        .onSubmit { Task { await model.addTypedTopic() } }
        Button("Add") { Task { await model.addTypedTopic() } }
          .disabled(model.newTopicText.isEmpty)
      }
      .macTooltip(Tooltips.setting(.topicSubscribe))
      Text(
        "Topics from your ntfy account are managed in the ntfy web app. "
          + "Muted topics are still stored in the history but stay out of All messages. A topic "
          + "hidden from All messages still notifies and keeps its own view."
      )
      .font(.caption)
      .foregroundStyle(.secondary)
    }
    .padding(12)
  }

  private func notify(_ row: TopicRow) -> Binding<TopicNotify> {
    Binding(
      get: { TopicNotify(row.settings) },
      set: { value in Task { await model.setNotify(value, topic: row.name) } })
  }

  private func inAll(_ row: TopicRow) -> Binding<Bool> {
    Binding(
      get: { !row.settings.isHiddenFromAll },
      set: { value in Task { await model.setHideFromAll(!value, topic: row.name) } })
  }

  private func origin(_ row: TopicRow) -> String {
    switch row.origin {
    case .server: "on the server"
    case .local: "added here"
    case .seen: "seen in the history"
    }
  }
}

/// The emoji of one topic, written on Return or when the field loses the focus.
private struct EmojiField: View {
  let model: SettingsModel
  let row: TopicRow
  @State private var emoji: String
  @FocusState private var focused: Bool

  init(model: SettingsModel, row: TopicRow) {
    self.model = model
    self.row = row
    _emoji = State(initialValue: row.settings.emoji ?? "")
  }

  var body: some View {
    TextField("Emoji", text: $emoji, prompt: Text(verbatim: "–"))
      .labelsHidden()
      .textFieldStyle(.roundedBorder)
      .multilineTextAlignment(.center)
      .focused($focused)
      .onSubmit(commit)
      .onChange(of: focused) { if !focused { commit() } }
      // Set from outside: the field follows, so a later commit cannot write the old value back.
      .onChange(of: row.settings.emoji) { emoji = row.settings.emoji ?? "" }
      // A table reuses its cells: the field follows the row it now shows.
      .onChange(of: row.name) { emoji = row.settings.emoji ?? "" }
      .macTooltip(Tooltips.setting(.topicEmoji))
  }

  private func commit() {
    guard emoji != (row.settings.emoji ?? "") else { return }
    Task { await model.setEmoji(emoji, topic: row.name) }
  }
}
