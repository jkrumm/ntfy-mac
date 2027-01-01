import AppKit
import BasaltCore
import NtfyAppLogic
import SwiftUI

/// One group in the menu bar panel: a button that opens it in History, and Done beside it. Done is
/// always there for VoiceOver and Tab; it is drawn while the pointer is over the row, the row is
/// chosen by key or Done has the focus. The newest message's buttons lie under the text, beside
/// the row's button and not inside it.
struct MenuPanelRow: View {
  let row: PanelRow
  let now: Date
  let chosen: Bool
  /// The buttons carry the number that presses them.
  let numbered: Bool
  let open: () -> Void
  let done: () -> Void
  let press: (PanelButton) -> Void
  @State private var hovering = false
  @FocusState private var doneFocused: Bool

  /// As wide as Done, which takes the place of the age.
  private static let ageWidth: CGFloat = 46
  private static let buttonHeight: CGFloat = 24
  /// Where the text starts: the row's inner padding, the mark and the gap after it.
  private static let textInset: CGFloat = 8 + 18 + 8

  var body: some View {
    Button(action: open) { label }
      .buttonStyle(MenuRowStyle(chosen: chosen, radius: 8))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(row.spoken(age: age))
      .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
      .accessibilityAction(.default, open)
      .help(row.title)
      .overlay(alignment: .topTrailing) {
        Button("Done", action: done)
          .buttonStyle(MenuDoneStyle(shown: showsDone))
          .focused($doneFocused)
          .help("Mark as done (⌘D)")
          .accessibilityLabel("Done: \(row.title)")
          .padding(.trailing, 8)
          .padding(.top, 3)
      }
      .overlay(alignment: .bottomLeading) { answers }
      .onHover { hovering = $0 }
      .padding(.horizontal, 6)
  }

  private var showsDone: Bool { hovering || chosen || doneFocused }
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
        // The room the buttons lie in.
        if !buttons.isEmpty { Color.clear.frame(height: Self.buttonHeight + 3) }
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var buttons: [PanelButton] { row.buttons(at: now) }

  private var answers: some View {
    HStack(spacing: 8) {
      ForEach(Array(buttons.enumerated()), id: \.element.id) { place, button in
        Button {
          // The next question moves under the pointer: a double click answers only one.
          if button.isAnswer, Self.isRepeatedClick { return }
          press(button)
        } label: {
          HStack(spacing: 6) {
            Text(verbatim: button.label)
              .lineLimit(1)
            if numbered {
              Text(verbatim: "\(place + 1)")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          .padding(.horizontal, 12)
          .frame(height: Self.buttonHeight)
        }
        .buttonStyle(MenuAnswerStyle())
        .help(button.label)
        .accessibilityLabel("\(button.label): \(row.title)")
      }
    }
    .padding(.leading, Self.textInset)
    .padding(.trailing, 8)
    .padding(.bottom, 6)
  }

  private static var isRepeatedClick: Bool {
    guard let event = NSApp.currentEvent, event.type == .leftMouseUp else { return false }
    return event.clickCount > 1
  }

  /// Hidden from VoiceOver: `PanelRow.spoken` says what the mark shows.
  @ViewBuilder private var mark: some View {
    switch row.mark {
    case .alarm:
      Image(systemName: "exclamationmark.circle.fill")
        .font(.system(size: 13))
        .foregroundStyle(Theme.Status.bad)
        .accessibilityHidden(true)
    case .open:
      Image(systemName: "circle.fill")
        .font(.system(size: 7))
        .baselineOffset(2)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    case .none:
      Color.clear.frame(height: 1)
    }
  }
}
