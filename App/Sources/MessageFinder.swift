import AppKit

/// The system's find bar over one message's text. `NSTextView` shows its own bar only in a scroll
/// view of its own, and this text sits in the pane's, so the finder is made here.
@MainActor
final class MessageFinder: NSObject {
  private let finder = NSTextFinder()
  private let textView: NSTextView
  private let scrollView: NSScrollView

  init(textView: NSTextView, scrollView: NSScrollView) {
    self.textView = textView
    self.scrollView = scrollView
    super.init()
    finder.client = self
    finder.findBarContainer = self
    finder.isIncrementalSearchingEnabled = true
  }

  /// Opens the bar, or gives its field the keyboard again.
  func show() {
    finder.performAction(.showFindInterface)
  }
}

extension MessageFinder: @preconcurrency NSTextFinderClient {
  var string: String { textView.string }
  nonisolated override var isSelectable: Bool { true }
  var isEditable: Bool { false }
  var allowsMultipleSelection: Bool { false }
  var firstSelectedRange: NSRange { textView.selectedRange() }

  var selectedRanges: [NSValue] {
    get { textView.selectedRanges }
    set { textView.selectedRanges = newValue }
  }

  var visibleCharacterRanges: [NSValue] {
    [NSValue(range: NSRange(location: 0, length: textView.string.utf16.count))]
  }

  func scrollRangeToVisible(_ range: NSRange) {
    textView.scrollRangeToVisible(range)
  }

  func contentView(at index: Int, effectiveCharacterRange range: NSRangePointer) -> NSView {
    range.pointee = NSRange(location: 0, length: textView.string.utf16.count)
    return textView
  }

  func rects(forCharacterRange range: NSRange) -> [NSValue]? {
    guard let layout = textView.layoutManager, let container = textView.textContainer else {
      return nil
    }
    let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    return [NSValue(rect: layout.boundingRect(forGlyphRange: glyphs, in: container))]
  }
}

extension MessageFinder: @preconcurrency NSTextFinderBarContainer {
  var findBarView: NSView? {
    get { scrollView.findBarView }
    set { scrollView.findBarView = newValue }
  }

  var isFindBarVisible: Bool {
    get { scrollView.isFindBarVisible }
    set {
      let closes = scrollView.isFindBarVisible && !newValue
      scrollView.isFindBarVisible = newValue
      // Once the finder has let go of the keyboard, the text takes it.
      if closes { Task { textView.window?.makeFirstResponder(textView) } }
    }
  }

  func findBarViewDidChangeHeight() {
    scrollView.findBarViewDidChangeHeight()
  }

  func contentView() -> NSView? { scrollView.contentView }
}
