/// A key the menu bar panel answers to.
public enum PanelKey: Sendable, Hashable, CaseIterable {
  /// `clear` is "Done All".
  case arrowUp, arrowDown, open, escape, done, clear, readAll, history, pause, settings, quit
  /// The buttons of the chosen row, by their place.
  case first, second, third

  /// The button a digit presses, from 0.
  fileprivate var place: Int {
    switch self {
    case .second: 1
    case .third: 2
    default: 0
    }
  }

  /// - Parameters:
  ///   - characters: what the key types, without its modifiers.
  ///   - command: Command is held.
  ///   - shift: Shift is held too, which only Read All takes. Any other modifier makes it no key of
  ///     the panel.
  public init?(_ characters: String, command: Bool, shift: Bool = false) {
    let keys =
      shift
      ? (command ? Self.shiftCommandKeys : [:]) : (command ? Self.commandKeys : Self.plainKeys)
    guard let key = keys[characters.lowercased()] else { return nil }
    self = key
  }

  /// The arrows, Return, Enter and Escape as AppKit types them, and the digits.
  private static let plainKeys: [String: PanelKey] = [
    "\u{F700}": .arrowUp, "\u{F701}": .arrowDown, "\r": .open, "\u{3}": .open, "\u{1B}": .escape,
    "p": .pause, "1": .first, "2": .second, "3": .third,
  ]
  private static let commandKeys: [String: PanelKey] = [
    "d": .done, "k": .clear, "y": .history, ",": .settings, "q": .quit,
  ]
  private static let shiftCommandKeys: [String: PanelKey] = ["k": .readAll]
}

/// An entry of the two lists that open below the header.
public enum PanelOption: Sendable, Hashable, CaseIterable {
  case hour, untilMorning, untilResume, presenting
  case settings, updates, quit

  public var title: String {
    switch self {
    case .hour: "For 1 hour"
    case .untilMorning: "Until 8:00"
    case .untilResume: "Until I resume"
    case .presenting: "While I present (1 hour)"
    case .settings: "Settings…"
    case .updates: "Check for Updates…"
    case .quit: "Quit ntfy-mac"
    }
  }
}

/// Which row or option of the panel is chosen, and what a key does about it. Plain state: the view
/// draws it and carries out the command a key gives back.
public struct PanelSelection: Sendable, Hashable {
  public enum Menu: Sendable, Hashable {
    case pause, more

    /// `updates`: this build can check for updates.
    public func options(updates: Bool) -> [PanelOption] {
      switch self {
      case .pause: [.hour, .untilMorning, .untilResume, .presenting]
      case .more: updates ? [.settings, .updates, .quit] : [.settings, .quit]
      }
    }
  }

  public enum Command: Sendable, Hashable {
    /// The row with this group key.
    case open(String)
    case done(String)
    /// `clear` is "Done All".
    case clear, readAll, history
    case choose(PanelOption)
    /// A button of a row.
    case press(PanelButton)
    case close
  }

  /// The group key of the chosen row; none at first.
  public private(set) var row: String?
  public private(set) var menu: Menu?
  public private(set) var option: PanelOption?
  /// A question was just answered: the numbers do nothing until the choice moves, so a second
  /// press never answers the next one.
  public private(set) var isResting = false

  public init() {}

  /// Opens the list, or closes it when it is the open one.
  public mutating func toggle(_ menu: Menu) {
    guard self.menu != menu else { return closeMenu() }
    self.menu = menu
    option = menu == .pause ? .untilMorning : .settings
  }

  public mutating func closeMenu() {
    menu = nil
    option = nil
  }

  /// Drops a choice that is no longer listed.
  public mutating func keep(_ rows: [String]) {
    if let row, !rows.contains(row) { self.row = nil }
  }

  /// Whether the buttons of the row `id` answer to their numbers now, and so show them.
  public func takesNumbers(_ id: String) -> Bool { row == id && menu == nil && !isResting }

  /// A button of the row `id`, by click or by number. Answering takes the row off the list, so
  /// the next one is chosen.
  public mutating func take(_ button: PanelButton, of id: String, rows: [String]) -> Command {
    if button.isAnswer {
      row = Self.neighbour(of: id, in: rows)
      isResting = true
    }
    return .press(button)
  }

  /// - Parameters:
  ///   - rows: the group keys as listed, top down.
  ///   - buttons: the buttons of each row that has some, by its key.
  public mutating func press(
    _ key: PanelKey, rows: [String], buttons: [String: [PanelButton]] = [:], updates: Bool
  ) -> Command? {
    keep(rows)
    switch key {
    case .arrowUp, .arrowDown:
      move(down: key == .arrowDown, rows: rows, updates: updates)
      return nil
    case .pause:
      toggle(.pause)
      return nil
    case .escape: return escape()
    case .open: return open()
    case .history: return .history
    case .settings: return .choose(.settings)
    case .quit: return .choose(.quit)
    // The keys that change the rows wait until the options are closed.
    case .done, .clear, .readAll: return menu == nil ? settle(key, rows: rows) : nil
    case .first, .second, .third: return number(key.place, rows: rows, buttons: buttons)
    }
  }

  private mutating func number(
    _ place: Int, rows: [String], buttons: [String: [PanelButton]]
  ) -> Command? {
    guard let row, takesNumbers(row), let list = buttons[row], list.indices.contains(place)
    else { return nil }
    return take(list[place], of: row, rows: rows)
  }

  private mutating func open() -> Command? {
    guard let option else { return row.map(Command.open) }
    closeMenu()
    return .choose(option)
  }

  private mutating func settle(_ key: PanelKey, rows: [String]) -> Command? {
    if key == .readAll { return .readAll }
    guard key == .done else { return .clear }
    guard let done = row else { return nil }
    row = Self.neighbour(of: done, in: rows)
    return .done(done)
  }

  private mutating func escape() -> Command? {
    if menu != nil {
      closeMenu()
    } else if row != nil {
      row = nil
    } else {
      return .close
    }
    return nil
  }

  private mutating func move(down: Bool, rows: [String], updates: Bool) {
    if let menu {
      option = Self.step(from: option, down: down, in: menu.options(updates: updates))
    } else {
      row = Self.step(from: row, down: down, in: rows)
      isResting = false
    }
  }

  /// The next one, held at both ends; without a choice, the end the key comes from.
  private static func step<Item: Equatable>(from current: Item?, down: Bool, in items: [Item])
    -> Item?
  {
    guard let current, let index = items.firstIndex(of: current) else {
      return down ? items.first : items.last
    }
    return items[min(max(index + (down ? 1 : -1), 0), items.count - 1)]
  }

  /// The row below one that is about to go, else the one above.
  private static func neighbour(of row: String, in rows: [String]) -> String? {
    guard let index = rows.firstIndex(of: row) else { return nil }
    if index + 1 < rows.count { return rows[index + 1] }
    return index > 0 ? rows[index - 1] : nil
  }
}
