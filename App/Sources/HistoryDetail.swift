import NtfyAppLogic
import SwiftUI

/// The selected message in full: header, actions, body, link, tags, attachment and the sender's
/// own actions.
struct HistoryDetail: View {
  let model: HistoryModel
  let detail: MessageDetail
  @Binding var quickLook: URL?
  @Binding var deleting: MessageKey?
  let report: (String) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        header
        HistoryDetailActions(model: model, detail: detail, deleting: $deleting)
        Divider()
        bodyText
        if let url = detail.clickURL { link(url) }
        if !detail.tagLabels.isEmpty { tags }
        if let file = detail.attachment {
          AttachmentPreview(
            model: model, key: detail.key, file: file, quickLook: $quickLook, report: report)
        }
        if !detail.actions.isEmpty { senderActions }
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
      HistoryFlowLayout(spacing: 10) {
        Label(detail.key.topic, systemImage: "number")
        Label {
          Text("\(detail.priority.name) priority")
        } icon: {
          Image(systemName: detail.priority.symbol ?? "minus")
        }
        .foregroundStyle(detail.priority.tint)
        Text(detail.time.formatted(date: .abbreviated, time: .standard))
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

  @ViewBuilder private var bodyText: some View {
    if detail.body.isEmpty {
      EmptyView()
    } else if detail.isMarkdown {
      Text(MessageBodyRenderer.render(detail.body)).textSelection(.enabled)
    } else {
      Text(verbatim: detail.body).textSelection(.enabled)
    }
  }

  private func link(_ url: URL) -> some View {
    Button {
      Task { _ = await model.open(url) }
    } label: {
      Label(url.absoluteString, systemImage: "link").lineLimit(1).truncationMode(.middle)
    }
    .buttonStyle(.link)
    .help("Open \(url.absoluteString)")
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

  /// The sender's buttons. None is a default button: a key press alone never runs one.
  private var senderActions: some View {
    HistoryFlowLayout(spacing: 6) {
      ForEach(detail.actions) { action in
        senderAction(action, state: state(of: action))
      }
    }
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
        case nil: EmptyView()
        }
        Text(verbatim: action.label)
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
    default: "Not available on a Mac."
    }
  }
}
