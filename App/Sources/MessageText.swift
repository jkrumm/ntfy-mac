import AppKit
import BasaltUI
import NtfyAppLogic
import NtfyCore
import SwiftUI

/// A message's title and text in one system text view, so a selection and a copy run across both.
struct MessageText: View {
  let model: HistoryModel
  let detail: MessageDetail
  let state: HistoryWindowState

  var body: some View {
    DocumentText(
      blocks, textScale: state.textSize.scale,
      allows: { URLPolicy.openable($0) != nil }
    )
    .environment(
      \.openURL,
      OpenURLAction { url in
        Task { await model.follow(url) }
        return .handled
      }
    )
    .accessibilityLabel("Message text")
    .background(MessageTextHandle(state: state))
  }

  private var blocks: [DocumentBlock] {
    MessageBodyRenderer.document(of: detail).map { DocumentBlock($0.kind.role, $0.text) }
  }
}

extension MessageBodyBlock.Kind {
  fileprivate var role: DocumentBlock.Kind {
    switch self {
    case .heading: .heading
    case .body: .body
    case .code: .code
    }
  }
}

/// Hands the window the text view that `DocumentText` made, which it has no other way to reach, and
/// keeps two keys the view would take while it has the keyboard: Cmd-F searches all messages and
/// Escape goes back to the list.
struct MessageTextHandle: NSViewRepresentable {
  let state: HistoryWindowState

  func makeNSView(context: Context) -> Handle {
    let view = Handle()
    view.state = state
    return view
  }

  func updateNSView(_ view: Handle, context: Context) {}

  @MainActor
  final class Handle: NSView {
    var state: HistoryWindowState?
    private var finder: MessageFinder?

    /// The one that came on screen last is the shown message's; the one before it can still be
    /// updated while it leaves.
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil { state?.textHandle = self }
    }

    /// Opens the find bar over the text and gives it the keyboard.
    func find() {
      guard let textView, let scrollView = enclosingScrollView else { return }
      // The text holds the keyboard first, so the menu's entries see where it came from.
      window?.makeFirstResponder(textView)
      let finder = self.finder ?? MessageFinder(textView: textView, scrollView: scrollView)
      self.finder = finder
      finder.show()
    }

    /// The text view next to this one, in the pane's scroll view.
    var textView: NSTextView? {
      func search(_ view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, !text.isFieldEditor, !text.isEditable { return text }
        return view.subviews.lazy.compactMap(search).first
      }
      return enclosingScrollView?.documentView.flatMap(search)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      guard let state, let textView, window?.firstResponder === textView else { return false }
      let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
      switch event.charactersIgnoringModifiers?.lowercased() {
      case "f" where modifiers == .command:
        state.requestedFocus = .search
      case "\u{1B}" where modifiers.isEmpty:
        // SwiftUI may still hold the list as focused, and would then not move the keyboard.
        window?.makeFirstResponder(nil)
        state.requestedFocus = .list
      default:
        return false
      }
      return true
    }
  }
}
