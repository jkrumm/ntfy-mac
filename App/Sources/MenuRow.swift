import SwiftUI

/// The fill behind a row or a small button of the menu bar panel: darker while it is chosen or
/// pressed, light under the pointer. It is a background only, so nothing moves.
struct MenuRowStyle: ButtonStyle {
  var chosen = false
  var radius: CGFloat = 6

  func makeBody(configuration: Configuration) -> some View {
    Fill(label: configuration.label, strong: chosen || configuration.isPressed, radius: radius)
  }

  private struct Fill<Label: View>: View {
    let label: Label
    let strong: Bool
    let radius: CGFloat
    @State private var hovering = false

    var body: some View {
      label
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: radius).fill(.primary.opacity(opacity)))
        .onHover { hovering = $0 }
    }

    private var opacity: Double {
      if strong { return 0.09 }
      return hovering ? 0.05 : 0
    }
  }
}

// Cache probe: one comment more.
