import AppKit
import Testing

/// A key a view test presses. Each host decides where to send the event.
enum TestKey {
  case down, enter, escape, tab, delete, pause, done, one, settings, find

  private struct Typed {
    let characters: String
    let code: UInt16
    var modifiers: NSEvent.ModifierFlags = []
  }

  private var typed: Typed {
    switch self {
    case .down: Typed(characters: "\u{F701}", code: 125, modifiers: [.numericPad, .function])
    case .enter: Typed(characters: "\r", code: 36)
    case .escape: Typed(characters: "\u{1B}", code: 53)
    case .tab: Typed(characters: "\t", code: 48)
    case .delete: Typed(characters: "\u{7F}", code: 51)
    case .pause: Typed(characters: "p", code: 35)
    case .done: Typed(characters: "d", code: 2, modifiers: .command)
    case .one: Typed(characters: "1", code: 18)
    // The comma is in the same place on the English and the German layout; Y is not.
    case .settings: Typed(characters: ",", code: 43, modifiers: .command)
    case .find: Typed(characters: "f", code: 3)
    }
  }

  /// The key going down in `window`, with `modifiers` on top of its own.
  @MainActor
  func event(_ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
    let typed = typed
    return try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: typed.modifiers.union(modifiers),
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: typed.characters,
        charactersIgnoringModifiers: typed.characters, isARepeat: false, keyCode: typed.code))
  }
}
