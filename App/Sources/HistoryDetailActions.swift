import BasaltCore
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
      .macTooltip(Tooltips.remind)
      Button(role: .destructive) {
        Task { deleting = await model.deletion(of: detail.key) }
      } label: {
        Label("Delete", systemImage: "trash")
      }
      .macTooltip(Tooltips.delete)
      Menu("More") {
        Button(group.isRead ? "Mark Unread" : "Mark Read") {
          Task { await model.setRead(!group.isRead, groupOf: detail.key) }
        }
        Button("Copy") { HistoryClipboard.copy(detail.copyText) }
      }
      .fixedSize()
      .macTooltip(Tooltips.moreActions)
    }
    .controlSize(.small)
  }

  /// The Done button while the group waits for it, "Done" as a state once all of it is, and
  /// nothing for what never needs it.
  @ViewBuilder private var done: some View {
    let pending = model.canDone(group)
    if pending || group.isAcknowledged {
      InPlaceSwap(showsFirst: pending) {
        Button {
          Task { await model.done(detail.key) }
        } label: {
          Label("Done", systemImage: "checkmark.circle")
        }
        .buttonStyle(.borderedProminent)
        // The hidden half of the swap has no tooltip.
        .macTooltip(pending ? Tooltips.done : nil)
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
/// a short cross-fade, or none under Reduce Motion.
struct InPlaceSwap<First: View, Second: View>: View {
  let showsFirst: Bool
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
    .basaltAnimation(.easeInOut(duration: 0.15), value: showsFirst)
  }
}
