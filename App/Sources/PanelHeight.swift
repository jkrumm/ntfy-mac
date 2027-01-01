import SwiftUI

/// The panel's height is its content's, up to `max`, whatever the window proposes. The window of
/// `MenuBarExtra` proposes the height it already has: a panel opened before its rows were read
/// stayed that short, and the list, which then chose to scroll, drew no row at all.
struct PanelHeight: Layout {
  let max: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let content = subviews.first else { return .zero }
    let ideal = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    return content.sizeThatFits(
      ProposedViewSize(width: proposal.width, height: min(ideal.height, max)))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
  }
}
