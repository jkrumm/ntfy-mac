import BasaltCore
import NtfyCore
import SwiftUI

/// How a priority shows: a symbol and a word as well as a colour, so colour is never the only cue.
extension Priority {
  /// Nil for the default priority, which needs no marker.
  var symbol: String? {
    switch rawValue {
    case 5: "exclamationmark.3"
    case 4: "exclamationmark.2"
    case 2: "arrow.down"
    case 1: "arrow.down.to.line"
    default: nil
    }
  }

  var name: String { label.capitalized }

  var tint: Color {
    switch rawValue {
    case 5: Theme.Status.bad
    case 4: Theme.Status.warn
    default: .secondary
    }
  }
}

extension Color {
  /// What is drawn on the fill of a selected row. The full colour, and heavy strokes where the
  /// shape is thin: on a light accent a thinner mark stays under 3:1.
  static let onSelection = Color(nsColor: .alternateSelectedControlTextColor)
}

/// The marker in a list row or the detail header; nothing for the default priority.
struct PriorityMarker: View {
  let priority: Priority
  @Environment(\.backgroundProminence) private var prominence

  var body: some View {
    if let symbol = priority.symbol {
      Image(systemName: symbol)
        // The thin strokes never fill a pixel at caption size, and on the selection they need to.
        .fontWeight(prominence == .increased ? .black : nil)
        // No status colour reads on the selection's fill; the symbol still says which one it is.
        .foregroundStyle(
          prominence == .increased ? AnyShapeStyle(Color.onSelection) : AnyShapeStyle(priority.tint)
        )
        .macTooltip(Tooltips.priority(priority.name))
        .accessibilityLabel("\(priority.name) priority")
    }
  }
}
