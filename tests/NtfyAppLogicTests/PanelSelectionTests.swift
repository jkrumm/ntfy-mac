import NtfyAppLogic
import Testing

/// Every key of the menu bar panel.
@Suite struct PanelSelectionTests {
  private let rows = ["a", "b", "c"]

  /// Presses the keys in turn and returns the last command.
  @discardableResult
  private func press(
    _ keys: PanelKey..., on selection: inout PanelSelection, updates: Bool = true
  ) -> PanelSelection.Command? {
    var last: PanelSelection.Command?
    for key in keys { last = selection.press(key, rows: rows, updates: updates) }
    return last
  }

  @Test func theKeysAreReadFromWhatTheyType() {
    let plain: [String: PanelKey] = [
      "\u{F700}": .arrowUp, "\u{F701}": .arrowDown, "\r": .open, "\u{3}": .open,
      "\u{1B}": .escape, "p": .pause, "P": .pause, "1": .first, "2": .second, "3": .third,
    ]
    let command: [String: PanelKey] = [
      "d": .done, "k": .clear, "y": .history, ",": .settings, "q": .quit,
    ]
    for (characters, key) in plain { #expect(PanelKey(characters, command: false) == key) }
    for (characters, key) in command { #expect(PanelKey(characters, command: true) == key) }
    #expect(Set(plain.values).union(command.values).union([.readAll]) == Set(PanelKey.allCases))
    #expect(PanelKey("k", command: true, shift: true) == .readAll)
    #expect(PanelKey("K", command: true, shift: true) == .readAll)
    #expect(PanelKey("d", command: true, shift: true) == nil)
    #expect(PanelKey("k", command: false, shift: true) == nil)
    #expect(PanelKey("d", command: false) == nil)
    #expect(PanelKey("p", command: true) == nil)
    #expect(PanelKey("", command: false) == nil)
  }

  @Test func noRowIsChosenAtFirst() {
    var selection = PanelSelection()
    #expect(selection.row == nil)
    #expect(press(.open, on: &selection) == nil)
    #expect(press(.done, on: &selection) == nil)
  }

  @Test func theArrowsMoveAndStopAtBothEnds() {
    var selection = PanelSelection()
    press(.arrowDown, on: &selection)
    #expect(selection.row == "a")
    press(.arrowDown, .arrowDown, .arrowDown, on: &selection)
    #expect(selection.row == "c")
    press(.arrowUp, .arrowUp, .arrowUp, on: &selection)
    #expect(selection.row == "a")
    var fromBelow = PanelSelection()
    press(.arrowUp, on: &fromBelow)
    #expect(fromBelow.row == "c")
  }

  @Test func returnOpensTheChosenRow() {
    var selection = PanelSelection()
    #expect(press(.arrowDown, .arrowDown, .open, on: &selection) == .open("b"))
  }

  @Test func doneMovesToTheNextRowAndFromTheLastOneUp() {
    var selection = PanelSelection()
    #expect(press(.arrowDown, .arrowDown, .done, on: &selection) == .done("b"))
    #expect(selection.row == "c")
    #expect(press(.done, on: &selection) == .done("c"))
    #expect(selection.row == "b")
    var only = PanelSelection()
    _ = only.press(.arrowDown, rows: ["a"], updates: true)
    #expect(only.press(.done, rows: ["a"], updates: true) == .done("a"))
    #expect(only.row == nil)
  }

  @Test func theCommandKeysNeedNoRow() {
    var selection = PanelSelection()
    #expect(press(.clear, on: &selection) == .clear)
    #expect(press(.readAll, on: &selection) == .readAll)
    #expect(press(.history, on: &selection) == .history)
    #expect(press(.settings, on: &selection) == .choose(.settings))
    #expect(press(.quit, on: &selection) == .choose(.quit))
  }

  @Test func pauseOpensItsOptionsAtUntilEight() {
    var selection = PanelSelection()
    press(.pause, on: &selection)
    #expect(selection.menu == .pause && selection.option == .untilMorning)
    #expect(PanelOption.untilMorning.title == "Until 8:00")
    #expect(press(.open, on: &selection) == .choose(.untilMorning))
    #expect(selection.menu == nil)
    #expect(press(.pause, .arrowDown, .open, on: &selection) == .choose(.untilResume))
    #expect(press(.pause, .arrowUp, .arrowUp, .open, on: &selection) == .choose(.hour))
    #expect(
      press(.pause, .arrowDown, .arrowDown, .arrowDown, .open, on: &selection)
        == .choose(.presenting))
    press(.pause, .pause, on: &selection)
    #expect(selection.menu == nil)
  }

  @Test func openOptionsKeepTheRowsStill() {
    var selection = PanelSelection()
    press(.arrowDown, .pause, .arrowDown, on: &selection)
    #expect(selection.row == "a")
    #expect(press(.done, on: &selection) == nil)
    #expect(press(.clear, on: &selection) == nil)
    #expect(press(.readAll, on: &selection) == nil)
  }

  @Test func escapeClosesTheOptionsThenTheChoiceThenThePanel() {
    var selection = PanelSelection()
    press(.arrowDown, .pause, on: &selection)
    #expect(press(.escape, on: &selection) == nil)
    #expect(selection.menu == nil && selection.row == "a")
    #expect(press(.escape, on: &selection) == nil)
    #expect(selection.row == nil)
    #expect(press(.escape, on: &selection) == .close)
  }

  @Test func aRowThatIsGoneIsNoLongerChosen() {
    var selection = PanelSelection()
    press(.arrowDown, on: &selection)
    selection.keep(["b", "c"])
    #expect(selection.row == nil)
  }

  /// The buttons of a question in the row `id`.
  private func question(_ id: String) -> [PanelButton] {
    ["Yes", "No"].enumerated().map { index, label in
      PanelButton(
        message: MessageKey(topic: "local", id: id), index: index, label: label, isAnswer: true)
    }
  }

  private var questions: [String: [PanelButton]] { ["a": question("a"), "b": question("b")] }

  private func type(
    _ key: PanelKey, on selection: inout PanelSelection,
    buttons: [String: [PanelButton]]? = nil
  ) -> PanelSelection.Command? {
    selection.press(key, rows: rows, buttons: buttons ?? questions, updates: true)
  }

  @Test func aNumberPressesTheButtonOfTheChosenRowOnce() {
    var selection = PanelSelection()
    _ = type(.arrowDown, on: &selection)
    #expect(type(.first, on: &selection) == .press(question("a")[0]))
    #expect(selection.row == "b")
  }

  @Test func numbersDoNothingWithoutARowOrAButtonAtThatPlace() {
    var selection = PanelSelection()
    #expect(type(.first, on: &selection) == nil)
    _ = type(.arrowDown, on: &selection)
    #expect(type(.third, on: &selection) == nil)
    #expect(selection.row == "a")
    var none = PanelSelection()
    #expect(type(.open, on: &none) == nil)
  }

  @Test func afterAnAnswerTheNumbersRestUntilTheChoiceMoves() {
    for key in [PanelKey.arrowDown, .arrowUp] {
      var selection = PanelSelection()
      _ = type(.arrowDown, on: &selection)
      _ = type(.first, on: &selection)
      #expect(type(.first, on: &selection) == nil)
      #expect(selection.isResting)
      _ = type(key, on: &selection)
      #expect(!selection.isResting)
    }
    var selection = PanelSelection()
    _ = type(.arrowDown, on: &selection)
    _ = type(.first, on: &selection)
    _ = type(.arrowUp, on: &selection)
    _ = type(.arrowDown, on: &selection)
    #expect(type(.second, on: &selection) == .press(question("b")[1]))
  }

  @Test func aSendersButtonKeepsTheRowAndTheNumbers() {
    let button = PanelButton(
      message: MessageKey(topic: "t", id: "a"), index: 0, label: "Open", isAnswer: false)
    var selection = PanelSelection()
    _ = type(.arrowDown, on: &selection)
    #expect(type(.first, on: &selection, buttons: ["a": [button]]) == .press(button))
    #expect(selection.row == "a" && !selection.isResting)
  }

  @Test func theGearListsUpdatesOnlyWhenTheyCanBeChecked() {
    #expect(PanelSelection.Menu.more.options(updates: true) == [.settings, .updates, .quit])
    #expect(PanelSelection.Menu.more.options(updates: false) == [.settings, .quit])
    var selection = PanelSelection()
    selection.toggle(.more)
    #expect(press(.arrowDown, .open, on: &selection, updates: false) == .choose(.quit))
  }
}
