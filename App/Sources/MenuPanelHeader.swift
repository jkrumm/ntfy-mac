import BasaltCore
import NtfyAppLogic
import SwiftUI

/// The top of the menu bar panel: the verdict, the line below it, Done All, Read All and the two
/// buttons whose options open in place. A SwiftUI `Menu` would close the panel.
struct MenuPanelHeader: View {
  let model: AppModel
  let updates: UpdateMenuModel
  let now: Date
  @Binding var selection: PanelSelection
  let choose: (PanelOption) -> Void
  /// Something is left for Done All.
  let canClear: Bool
  let perform: (PanelSelection.Command) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // The status line sits under both, so the buttons take no width from it.
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Text(verbatim: model.verdict)
            .font(.title3.weight(.semibold))
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
          Spacer(minLength: 0)
          HStack(spacing: 4) {
            action(
              .clear, "Done All", "checkmark.circle", tip: Tooltips.doneAll(enabled: canClear),
              enabled: canClear)
            action(
              .readAll, "Read All", "envelope.open",
              tip: Tooltips.readAll(enabled: model.canReadAll), enabled: model.canReadAll)
            button(
              .pause, "Pause", model.isHolding ? "bell.slash.fill" : "bell.slash",
              tip: Tooltips.pause)
            button(.more, "More", "gearshape", tip: Tooltips.more)
          }
          .font(.system(size: 14))
          .foregroundStyle(.secondary)
        }
        status
      }
      .padding(.leading, 14)
      .padding(.trailing, 8)
      .padding(.top, 10)
      .padding(.bottom, 10)
      if let menu = selection.menu { options(menu) }
    }
  }

  private var status: some View {
    HStack(spacing: 4) {
      // The line beside it says what holds.
      if model.isHolding { Image(systemName: "bell.slash.fill").accessibilityHidden(true) }
      Text(verbatim: model.statusLine(now: now)).lineLimit(1)
      if model.canEndHold {
        Button {
          Task { await model.endHold() }
        } label: {
          Text("Resume").frame(minHeight: 24).contentShape(Rectangle())
        }
        .buttonStyle(.link)
        .macTooltip(Tooltips.resume)
        // The hit area is taller than the line; the line keeps its height.
        .padding(.vertical, -5)
        .padding(.leading, 4)
      }
    }
    .font(.callout)
    .foregroundStyle(.secondary)
  }

  private func button(
    _ menu: PanelSelection.Menu, _ title: String, _ symbol: String, tip: MacTooltip
  ) -> some View {
    Button {
      selection.toggle(menu)
    } label: {
      Label(title, systemImage: symbol)
        .labelStyle(.iconOnly)
        .frame(width: 28, height: 24)
    }
    .buttonStyle(MenuRowStyle(chosen: selection.menu == menu))
    .macTooltip(tip)
    .accessibilityValue(selection.menu == menu ? "Expanded" : "Collapsed")
  }

  private func action(
    _ command: PanelSelection.Command, _ title: String, _ symbol: String, tip: MacTooltip,
    enabled: Bool
  ) -> some View {
    Button {
      perform(command)
    } label: {
      Label(title, systemImage: symbol)
        .labelStyle(.iconOnly)
        .frame(width: 28, height: 24)
    }
    .buttonStyle(MenuRowStyle())
    .disabled(!enabled)
    .macTooltip(tip)
  }

  private func options(_ menu: PanelSelection.Menu) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(menu.options(updates: updates.canCheck), id: \.self) { option in
        let chosen = selection.option == option
        Button {
          choose(option)
        } label: {
          HStack {
            Text(option.title)
            Spacer()
            if chosen { Text("↩").foregroundStyle(.secondary).accessibilityHidden(true) }
          }
          .padding(.horizontal, 8)
          .frame(height: 26)
        }
        .buttonStyle(MenuRowStyle(chosen: chosen))
        .accessibilityAddTraits(chosen ? .isSelected : [])
      }
      if menu == .more, case .blocked(let reason) = updates.state {
        Text(verbatim: reason)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(8)
      }
    }
    .padding(6)
    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    .padding(.horizontal, 8)
    .padding(.bottom, 8)
  }
}
