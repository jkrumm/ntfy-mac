import SwiftUI

/// The History content column: the message list on top and the selected message below it, with a
/// draggable divider. The bottom pane is gone while `showsBottom` is false, so the list fills the
/// column. The bottom pane's share of the height is kept in AppStorage, so it survives closing and
/// reopening the window.
private let paneMinHeight: CGFloat = 160
private let dividerHeight: CGFloat = 9

struct HistoryPaneSplit<Top: View, Bottom: View>: View {
  let showsBottom: Bool
  @ViewBuilder let top: () -> Top
  @ViewBuilder let bottom: () -> Bottom

  @AppStorage("history.detailFraction") private var detailFraction = 0.4
  /// The bottom pane's height when the current drag began; nil between drags.
  @State private var dragStart: CGFloat?

  var body: some View {
    GeometryReader { proxy in
      let total = proxy.size.height
      VStack(spacing: 0) {
        top()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        if showsBottom {
          divider(total: total)
          bottom()
            .frame(maxWidth: .infinity)
            .frame(height: paneHeight(total))
        }
      }
    }
  }

  private func divider(total: CGFloat) -> some View {
    Color.clear
      .frame(height: dividerHeight)
      .overlay { Rectangle().fill(.separator).frame(height: 1) }
      .contentShape(Rectangle())
      .pointerStyle(.rowResize)
      .gesture(
        DragGesture(coordinateSpace: .global)
          .onChanged { value in
            let start = dragStart ?? paneHeight(total)
            dragStart = start
            setPaneHeight(start - value.translation.height, total: total)
          }
          .onEnded { _ in dragStart = nil }
      )
  }

  private func paneHeight(_ total: CGFloat) -> CGFloat {
    clamped(total * CGFloat(detailFraction), total: total)
  }

  private func setPaneHeight(_ height: CGFloat, total: CGFloat) {
    guard total > 0 else { return }
    detailFraction = Double(clamped(height, total: total) / total)
  }

  /// Keeps the bottom pane between its minimum and the height that leaves the list its minimum.
  private func clamped(_ height: CGFloat, total: CGFloat) -> CGFloat {
    let upper = max(paneMinHeight, total - paneMinHeight - dividerHeight)
    return min(max(height, paneMinHeight), upper)
  }
}
