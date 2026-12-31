import BasaltUI
import NtfyAppLogic
import SwiftUI

/// One group in the menu bar panel: a button that opens it in History, with Done beside it while the
/// pointer is over the row or the row is chosen by key.
struct MenuPanelRow: View {
  let row: PanelRow
  let now: Date
  let chosen: Bool
  let open: () -> Void
  let done: () -> Void
  @State private var hovering = false

  /// As wide as Done, which takes the place of the age.
  private static let ageWidth: CGFloat = 46

  var body: some View {
    Button(action: open) { label }
      .buttonStyle(MenuRowStyle(chosen: chosen, radius: 8))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(row.title), \(row.detail), \(age)")
      .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
      .accessibilityAction(.default, open)
      .accessibilityAction(named: "Done", done)
      .help(row.title)
      .overlay(alignment: .topTrailing) {
        if showsDone {
          Button("Done", action: done)
            .controlSize(.small)
            .help("Mark as done (⌘D)")
            .accessibilityHidden(true)
            .padding(.trailing, 8)
            .padding(.top, 5)
        }
      }
      .onHover { hovering = $0 }
      .padding(.horizontal, 6)
  }

  private var showsDone: Bool { hovering || chosen }
  private var age: String { PanelText.age(of: row.group.last, now: now) }

  private var label: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      mark.frame(width: 18)
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: row.title)
            .font(.body.weight(.medium))
            .lineLimit(1)
          Spacer(minLength: 0)
          Text(verbatim: age)
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize()
            .frame(minWidth: Self.ageWidth, alignment: .trailing)
            .opacity(showsDone ? 0 : 1)
        }
        Text(verbatim: row.detail)
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private var mark: some View {
    switch row.mark {
    case .alarm:
      Image(systemName: "exclamationmark.circle.fill")
        .font(.system(size: 13))
        .foregroundStyle(Theme.Status.bad)
    case .open:
      Image(systemName: "circle.fill")
        .font(.system(size: 7))
        .baselineOffset(2)
        .foregroundStyle(.secondary)
    case .none:
      Color.clear.frame(height: 1)
    }
  }
}
