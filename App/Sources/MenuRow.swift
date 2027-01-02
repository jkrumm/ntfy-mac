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
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
      label
        .opacity(isEnabled ? 1 : 0.35)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: radius).fill(.primary.opacity(opacity)))
        .onHover { hovering = $0 }
    }

    private var opacity: Double {
      if !isEnabled { return 0 }
      if strong { return 0.09 }
      return hovering ? 0.05 : 0
    }
  }
}

/// A button on a row of the menu bar panel.
struct MenuAnswerStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        RoundedRectangle(cornerRadius: 6)
          .fill(.primary.opacity(configuration.isPressed ? 0.2 : 0.08))
      )
      .contentShape(Rectangle())
  }
}

/// Done on a row of the menu bar panel. While it is not `shown` it draws nothing but keeps its place,
/// so VoiceOver and Tab still reach it.
struct MenuDoneStyle: ButtonStyle {
  let shown: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.subheadline)
      .padding(.horizontal, 8)
      .frame(minHeight: 24)
      .background(
        RoundedRectangle(cornerRadius: 6)
          .fill(.primary.opacity(configuration.isPressed ? 0.2 : 0.09))
      )
      .opacity(shown ? 1 : 0)
      .contentShape(Rectangle())
  }
}
