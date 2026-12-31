import BasaltUI
import NtfyAppLogic
import SwiftUI

/// Done (where it applies), remind and delete for the shown group, and under More the read state
/// and Copy.
///
/// Done changes the messages, and the bar must not move for it: the button and the state share one
/// slot (`InPlaceSwap`) sized for the wider of the two.
struct HistoryDetailActions: View {
  let model: HistoryModel
  let detail: MessageDetail
  let group: HistoryRow
  @Binding var deleting: HistoryDeletion?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 6) {
      done
      Menu {
        ForEach(RemindChoice.allCases, id: \.self) { choice in
          Button(choice.title) { Task { await model.remind(choice, detail.key) } }
        }
      } label: {
        Label("Remind", systemImage: "bell")
      }
      .fixedSize()
      .help("Show this message again later")
      Button(role: .destructive) {
        Task { deleting = await model.deletion(of: detail.key) }
      } label: {
        Label("Delete", systemImage: "trash")
      }
      .help("Delete")
      Menu("More") {
        Button(group.isRead ? "Mark Unread" : "Mark Read") {
          Task { await model.setRead(!group.isRead, groupOf: detail.key) }
        }
        Button("Copy") { HistoryClipboard.copy(detail.copyText) }
      }
      .fixedSize()
    }
    .controlSize(.small)
  }

  /// The Done button while the group waits for it, "Done" as a state once all of it is, and
  /// nothing for what never needs it.
  @ViewBuilder private var done: some View {
    let pending = model.canDone(group)
    if pending || group.isAcknowledged {
      InPlaceSwap(showsFirst: pending, animated: !reduceMotion) {
        Button {
          Task { await model.done(detail.key) }
        } label: {
          Label("Done", systemImage: "checkmark.circle")
        }
        .buttonStyle(.borderedProminent)
      } second: {
        Label("Done", systemImage: "checkmark.circle.fill")
          .font(.subheadline)
          .foregroundStyle(Theme.Status.good)
      }
    }
  }
}

/// Two states of one control in one slot: both are laid out, so the slot has the size of the wider
/// and taller of them whichever shows, and the other is invisible and out of reach. The change is
/// a short cross-fade, or none when `animated` is false (Reduce Motion).
struct InPlaceSwap<First: View, Second: View>: View {
  let showsFirst: Bool
  let animated: Bool
  @ViewBuilder let first: First
  @ViewBuilder let second: Second

  var body: some View {
    ZStack {
      first
        .disabled(!showsFirst)
        .opacity(showsFirst ? 1 : 0)
        .allowsHitTesting(showsFirst)
        .accessibilityHidden(!showsFirst)
      second
        .opacity(showsFirst ? 0 : 1)
        .allowsHitTesting(!showsFirst)
        .accessibilityHidden(showsFirst)
    }
    .animation(animated ? .easeInOut(duration: 0.15) : nil, value: showsFirst)
  }
}
