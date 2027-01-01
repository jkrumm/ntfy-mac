import NtfyAppLogic
import SwiftUI

/// The selected message in full: title, its group's times, the group's actions, the text with the
/// link and the sender's own buttons right under it, tags and attachment.
struct HistoryDetail: View {
  let model: HistoryModel
  let detail: MessageDetail
  let group: HistoryRow
  @Binding var quickLook: URL?
  @Binding var deleting: HistoryDeletion?
  let report: (String) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        header
        HistoryDetailActions(
          model: model, detail: detail, group: group, deleting: $deleting)
        Divider()
        bodyText
          .frame(maxWidth: 640, alignment: .leading)
        if let question = detail.question { answers(question) }
        if detail.clickURL != nil || !detail.actions.isEmpty { buttons }
        if !detail.tagLabels.isEmpty { tags }
        if let file = detail.attachment {
          AttachmentPreview(
            model: model, key: detail.key, file: file, quickLook: $quickLook, report: report)
        }
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(verbatim: detail.title)
        .font(.title3.bold())
        .textSelection(.enabled)
      HistoryFlowLayout(spacing: 6) {
        Text(verbatim: "\(detail.key.topic),")
        let priority = detail.priority.name.lowercased()
        Text(verbatim: group.count > 1 ? "\(priority)," : priority)
          .foregroundStyle(detail.priority.tint)
        times
        if let remindAt = detail.remindAt {
          Label(
            "Reminder \(remindAt.formatted(date: .abbreviated, time: .shortened))",
            systemImage: "bell")
        }
      }
      .font(.callout)
      .foregroundStyle(.secondary)
    }
  }

  /// How often the group happened and when: each time of a small group, else one line.
  @ViewBuilder private var times: some View {
    let times = HistoryTimes(of: group, shown: detail.key)
    if times.isSummed {
      // One child of the flow, so the line wraps as a whole or not at all.
      // No spacing: each text carries its own, so no comma stands off its time.
      HStack(spacing: 0) {
        let often = group.count > 1 ? "\(group.count) times" : "\(times.all.count) messages"
        Text(verbatim: "\(often), first ")
        time(of: times.first, spoken: "First")
        Text(verbatim: ", last ")
        time(of: times.last, spoken: "Last")
        Text(verbatim: ", shown ")
        everyTime(times)
      }
      .fixedSize()
    } else {
      if group.count > 1 { Text(verbatim: "\(group.count) times:") }
      ForEach(times.all) { message in time(of: message) }
    }
  }

  /// A time of the group, which selects that message; in a small group the shown one stands out.
  private func time(of message: MessageRow, spoken: String? = nil) -> some View {
    let shown = message.key == detail.key && spoken == nil
    let label = clock(message.time)
    return Button {
      model.setSelection(message.key)
    } label: {
      Text(verbatim: label)
        .fontWeight(shown ? .semibold : .regular)
        .underline(shown && group.messages.count > 1)
        .monospacedDigit()
    }
    .buttonStyle(.plain)
    .foregroundStyle(shown ? .primary : .secondary)
    .accessibilityLabel(spoken.map { "\($0), \(label)" } ?? label)
    .accessibilityAddTraits(shown ? .isSelected : [])
  }

  /// The shown message's time, and behind it every message of the group, to pick one. The menu
  /// counts seconds: a burst falls into one minute.
  private func everyTime(_ times: HistoryTimes) -> some View {
    Menu {
      Picker(
        "Message",
        selection: Binding(get: { detail.key }, set: { model.setSelection($0) })
      ) {
        ForEach(times.all) { message in
          Text(verbatim: clock(message.time, seconds: true)).tag(message.key)
        }
      }
      .pickerStyle(.inline)
      .labelsHidden()
    } label: {
      Text(verbatim: clock(times.shown.time))
        .fontWeight(.semibold)
        .monospacedDigit()
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .foregroundStyle(.primary)
    .help("Show another message of this group")
    .accessibilityLabel("Shown message, \(clock(times.shown.time))")
  }

  /// The time of day, with the date where the group spans more than one day.
  private func clock(_ date: Date, seconds: Bool = false) -> String {
    let oneDay = group.messages.allSatisfy {
      Calendar.current.isDate($0.time, inSameDayAs: detail.time)
    }
    return date.formatted(
      date: oneDay ? .omitted : .abbreviated, time: seconds ? .standard : .shortened)
  }

  @ViewBuilder private var bodyText: some View {
    if detail.body.isEmpty {
      EmptyView()
    } else if detail.isMarkdown {
      Text(MessageBodyRenderer.render(detail.body)).textSelection(.enabled)
    } else {
      Text(verbatim: detail.body).textSelection(.enabled)
    }
  }

  /// The options of a question, or what became of it.
  private func answers(_ question: MessageDetail.Question) -> some View {
    // Draws again at the moment nobody waits any more.
    TimelineView(.explicit([question.expires ?? .distantPast])) { _ in
      switch question.status(at: Date()) {
      case .open(let options):
        HistoryFlowLayout(spacing: 6) {
          ForEach(options) { option in
            senderAction(option, state: state(of: option))
          }
        }
      case .answered(let answer):
        Label("Answered: \(answer)", systemImage: "checkmark.circle")
          .foregroundStyle(.secondary)
      case .closed:
        Label("No longer waiting", systemImage: "clock")
          .foregroundStyle(.secondary)
      }
    }
  }

  private var tags: some View {
    HistoryFlowLayout(spacing: 4) {
      ForEach(Array(detail.tagLabels.enumerated()), id: \.offset) { _, label in
        Text(verbatim: label)
          .font(.caption)
          .padding(.horizontal, 7)
          .padding(.vertical, 2)
          .background(.primary.opacity(0.08), in: Capsule())
      }
    }
  }

  /// The link and the sender's buttons. None is a default button: a key press alone never runs one.
  private var buttons: some View {
    HistoryFlowLayout(spacing: 6) {
      if let url = detail.clickURL { link(url) }
      ForEach(detail.actions) { action in
        senderAction(action, state: state(of: action))
      }
    }
  }

  private func link(_ url: URL) -> some View {
    Button {
      Task { _ = await model.open(url) }
    } label: {
      Label(url.host().map { "Open \($0)" } ?? "Open Link", systemImage: "link")
        .lineLimit(1)
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .help("Open \(url.absoluteString)")
  }

  private func state(of action: MessageDetail.Action) -> SenderActionState? {
    model.actionStates[ActionID(message: detail.key, index: action.index)]
  }

  private func senderAction(_ action: MessageDetail.Action, state: SenderActionState?)
    -> some View
  {
    Button {
      let key = detail.key
      Task { await model.perform(actionAt: action.index, of: key) }
    } label: {
      HStack(spacing: 4) {
        switch state {
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark").accessibilityLabel("Done")
        case .copied: Image(systemName: "checkmark").accessibilityHidden(true)
        case nil: EmptyView()
        }
        if case .copied = state {
          Text("Copied")
        } else {
          Text(verbatim: action.label)
        }
      }
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .disabled(!action.canRun || state == .running)
    .help(help(for: action))
  }

  private func help(for action: MessageDetail.Action) -> String {
    switch (action.kind, action.canRun) {
    case ("view", true): "Open the link"
    case ("view", false): "This link cannot be opened."
    case ("http", true): "Send the sender's request"
    case ("http", false): "This request has no target."
    case ("copy", true): "Copy the sender's text"
    case ("copy", false): "There is nothing to copy."
    case ("answer", true): "Answer the question"
    default: "Not available on a Mac."
    }
  }
}
