// One file: `swiftc` takes top-level code from a single one, and gui/check.sh compiles it alone.
// swiftlint:disable file_length

// gui-drive: reads the running app through the accessibility API and posts real key presses and clicks.
// Runs only in the throwaway guest of `make gui-check` (gui/guest.sh).
//
//   gui-drive <verb> [argument]      GUI_STEP names the step in a failure, GUI_BUNDLE the app
//
//   open-panel                clicks the app's menu bar item and waits for the panel
//   close-panel               clicks it again and waits until the panel is gone
//   key <[cmd-]name>          down, up, return, escape, delete, tab, or one letter or comma
//   type <text>
//   click <label>             clicks the button or text with this label (of the question, if one is open)
//   hover <label>             moves the pointer onto the button with this label
//   expect-tooltip <text>     a tooltip with this text is shown, and the window it belongs to is still there
//   appearance <light|dark>   switches the guest's appearance
//   expect-focus <label>      the keyboard is in the element with this label or kind, or inside it
//   expect-selected <title>   a selected row shows this title
//   expect-open <text>        the front window shows this text outside its lists
//   expect-rows <n>           the front window lists n messages
//   expect-closed             the menu bar panel is gone
//   expect-front              the app is the one in front and one of its windows (not the panel) has the keyboard
//   expect-no-window          the app shows no window
//   shot <file>               captures the screen where the front window is; with GUI_LOOK set, fails when
//                             the picture is not that light or dark
//   tree                      prints what the app exposes
//
// An expect waits up to 10 s, then exits 1.
import AppKit
import ApplicationServices

let environment = ProcessInfo.processInfo.environment
let bundle = environment["GUI_BUNDLE"] ?? "com.jkrumm.ntfy-mac"
let step = environment["GUI_STEP"] ?? "unnamed step"
let arguments = Array(CommandLine.arguments.dropFirst())

func fail(_ reason: String) -> Never {
  FileHandle.standardError.write(Data("gui-drive: FAILED at step '\(step)': \(reason)\n".utf8))
  exit(1)
}

guard let verb = arguments.first else { fail("no verb") }
guard AXIsProcessTrusted() else { fail("no Accessibility permission") }

func application() -> AXUIElement {
  guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
  else { fail("the app \(bundle) is not running") }
  return AXUIElementCreateApplication(running.processIdentifier)
}

func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
  var result: CFTypeRef?
  return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success
    ? result : nil
}

func string(_ element: AXUIElement, _ name: String) -> String? { value(element, name) as? String }

func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
  value(element, name) as? [AXUIElement] ?? []
}

func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
  guard let found = value(parent, name), CFGetTypeID(found) == AXUIElementGetTypeID() else {
    return nil
  }
  // The type is checked above.
  return unsafeDowncast(found, to: AXUIElement.self)
}

func role(_ element: AXUIElement) -> String { string(element, kAXRoleAttribute) ?? "" }

/// What the element calls itself: its label, title or value.
func names(_ element: AXUIElement) -> [String] {
  [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXIdentifierAttribute]
    .compactMap { string(element, $0) }.filter { !$0.isEmpty }
}

func walk(_ root: AXUIElement, depth: Int = 0, _ visit: (AXUIElement, Int) -> Void) {
  visit(root, depth)
  guard depth < 40 else { return }
  for child in elements(root, kAXChildrenAttribute) { walk(child, depth: depth + 1, visit) }
}

func all(_ root: AXUIElement, where matches: (AXUIElement) -> Bool) -> [AXUIElement] {
  var found: [AXUIElement] = []
  walk(root) { element, _ in if matches(element) { found.append(element) } }
  return found
}

func text(of root: AXUIElement) -> String {
  var parts: [String] = []
  walk(root) { element, _ in parts += names(element) }
  return parts.joined(separator: " | ")
}

/// The menu bar panel is the app's system dialog with buttons: a tooltip's window calls itself a
/// system dialog too, and has none.
func panel() -> AXUIElement? {
  elements(application(), kAXWindowsAttribute).first {
    string($0, kAXSubroleAttribute) == "AXSystemDialog"
      && !all($0) { role($0) == kAXButtonRole }.isEmpty
  }
}

/// A list row and its words: the messages of History, not the day headings between them.
func messageRows(_ window: AXUIElement) -> [AXUIElement] {
  // The panel has one Done button for each row.
  if string(window, kAXSubroleAttribute) == "AXSystemDialog" {
    return all(window) {
      role($0) == kAXButtonRole && names($0).contains { $0.hasPrefix("Done: ") }
    }
  }
  let lists = all(window) { role($0) == kAXOutlineRole && !names($0).contains("Sidebar") }
  return lists.flatMap { list in elements(list, kAXRowsAttribute) }.filter { row in
    all(row) { role($0) == "AXHeading" }.isEmpty
  }
}

/// The words of the window outside its lists: the title, the toolbar and the open message.
func openText(of root: AXUIElement) -> String {
  if role(root) == kAXOutlineRole { return "" }
  return (names(root) + elements(root, kAXChildrenAttribute).map { openText(of: $0) })
    .joined(separator: " | ")
}

/// The window with the keyboard, else the first one: the menu bar panel counts as a window.
func frontWindow() -> AXUIElement? {
  let app = application()
  return element(app, kAXFocusedWindowAttribute) ?? elements(app, kAXWindowsAttribute).first
}

func read(
  _ element: AXUIElement, _ name: String, _ type: AXValueType, _ into: UnsafeMutableRawPointer
) -> Bool {
  guard let found = value(element, name), CFGetTypeID(found) == AXValueGetTypeID() else {
    return false
  }
  return AXValueGetValue(unsafeDowncast(found, to: AXValue.self), type, into)
}

func frame(_ element: AXUIElement) -> CGRect? {
  var origin = CGPoint.zero
  var extent = CGSize.zero
  guard read(element, kAXPositionAttribute, .cgPoint, &origin),
    read(element, kAXSizeAttribute, .cgSize, &extent)
  else { return nil }
  return CGRect(origin: origin, size: extent)
}

func waitFor(_ what: String, _ seen: @autoclosure () -> String, _ holds: () -> Bool) {
  let deadline = Date().addingTimeInterval(10)
  while Date() < deadline {
    if holds() { return }
    usleep(200_000)
  }
  fail("expected \(what); \(seen())")
}

let keyCodes: [String: CGKeyCode] = [
  "a": 0, "s": 1, "d": 2, "f": 3, "k": 40, "y": 16, "q": 12, "p": 35, ",": 43, "w": 13,
  "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "down": 125, "up": 126,
]

func post(_ code: CGKeyCode, command: Bool, text: String? = nil) {
  let source = CGEventSource(stateID: .hidSystemState)
  for down in [true, false] {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else {
      fail("no key event")
    }
    event.flags = command ? .maskCommand : []
    if let text {
      let units = Array(text.utf16)
      event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
    }
    event.post(tap: .cghidEventTap)
    usleep(30_000)
  }
  // The app handles the press before the next verb reads it.
  usleep(300_000)
}

func click(_ area: CGRect) {
  let point = CGPoint(x: area.midX, y: area.midY)
  for kind in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
    CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: .left)?
      .post(tap: .cghidEventTap)
    usleep(80_000)
  }
  usleep(300_000)
}

/// The first button of the front window with this label.
func button(labelled label: String) -> CGRect {
  var target: CGRect?
  waitFor("a button labelled '\(label)'", "none in the front window") {
    target = frontWindow().flatMap { window in
      all(window) {
        [kAXButtonRole, kAXMenuButtonRole].contains(role($0)) && names($0).contains(label)
      }.first.flatMap(frame)
    }
    return target != nil
  }
  guard let target else { fail("no button labelled '\(label)'") }
  return target
}

/// Comes onto the button from beside it, as a pointer does: a view hears of the pointer only when
/// it moves in.
func hover(_ area: CGRect) {
  let points = [
    CGPoint(x: area.midX, y: area.maxY + 40), CGPoint(x: area.midX - 2, y: area.midY),
    CGPoint(x: area.midX, y: area.midY),
  ]
  for point in points {
    CGEvent(
      mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
      .post(tap: .cghidEventTap)
    usleep(100_000)
  }
}

func argument() -> String {
  guard arguments.count > 1 else { fail("\(verb) needs an argument") }
  return arguments[1]
}

func menuBarItem() -> AXUIElement? {
  element(application(), "AXExtrasMenuBar").flatMap { elements($0, kAXChildrenAttribute).first }
}

/// Clicks the menu bar item as a person would, which lets the app come to the front. After the app was
/// started a second time the guest delivers no click to its new item: then it is pressed through accessibility.
func toggleMenuBarItem(until holds: () -> Bool) -> Bool {
  var area: CGRect?
  var last: CGRect?
  // The item widens when its count appears: click where it has come to rest.
  waitFor("the menu bar item", "the app has none, or it does not stand still") {
    last = area
    area = menuBarItem().flatMap(frame)
    usleep(300_000)
    return area != nil && area == last
  }
  if let area { click(area) }
  for _ in 0..<15 where !holds() { usleep(200_000) }
  if holds() { return true }
  print("gui-drive: the click did nothing, pressing the menu bar item")
  if let item = menuBarItem() { AXUIElementPerformAction(item, kAXPressAction as CFString) }
  for _ in 0..<25 where !holds() { usleep(200_000) }
  return holds()
}

/// The mean brightness of a picture, 0 for black and 1 for white.
func brightness(of file: String) -> Double {
  let picture = NSImage(contentsOfFile: file)
  guard let image = picture?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fail("cannot read the picture \(file)")
  }
  let side = 32
  var pixels = [UInt8](repeating: 0, count: side * side)
  pixels.withUnsafeMutableBytes { buffer in
    let context = CGContext(
      data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    context?.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
  }
  return pixels.reduce(0.0) { $0 + Double($1) } / Double(pixels.count) / 255
}

switch verb {
case "open-panel":
  guard toggleMenuBarItem(until: { panel() != nil }) else {
    fail("expected the panel; no panel opened")
  }
  // Its rows and its height follow the first frame.
  usleep(1_000_000)

case "close-panel":
  guard toggleMenuBarItem(until: { panel() == nil }) else {
    fail("expected the panel closed; it is still there")
  }

case "key":
  var name = argument()
  let command = name.hasPrefix("cmd-")
  if command { name.removeFirst(4) }
  guard let code = keyCodes[name] else { fail("unknown key \(name)") }
  post(code, command: command)

case "type":
  for character in argument() { post(49, command: false, text: String(character)) }

case "click":
  let label = argument()
  var target: CGRect?
  waitFor("an element labelled '\(label)'", "none in the front window") {
    target = frontWindow().flatMap { window in
      // A question over the window holds the button that counts.
      let question = elements(window, kAXChildrenAttribute).first { role($0) == kAXSheetRole }
      return all(question ?? window) {
        [kAXButtonRole, kAXStaticTextRole].contains(role($0))
          // A sidebar row says its count after its name.
          && names($0).contains { $0 == label || $0.hasPrefix("\(label), ") }
      }.first.flatMap(frame)
    }
    return target != nil
  }
  if let target { click(target) }

case "expect-focus":
  let label = argument()
  var seen = "nothing has the focus"
  waitFor("the focus in '\(label)'", seen) {
    var current = element(application(), kAXFocusedUIElementAttribute)
    if let current { seen = "it is in \(role(current)) \(names(current))" }
    while let next = current, role(next) != kAXWindowRole {
      let kind = [role(next), string(next, kAXSubroleAttribute) ?? ""]
      if names(next).contains(label) || kind.contains(label) { return true }
      current = element(next, kAXParentAttribute)
    }
    return false
  }

case "expect-selected":
  let title = argument()
  var seen = "nothing is selected"
  waitFor("'\(title)' selected", seen) {
    guard let window = frontWindow() else { return false }
    let selected = all(window) { (value($0, kAXSelectedAttribute) as? Bool) == true }
    if !selected.isEmpty { seen = "selected: \(selected.map { text(of: $0) })" }
    return selected.contains { text(of: $0).contains(title) }
  }

case "expect-open":
  let wanted = argument()
  waitFor("'\(wanted)' open", "the front window does not show it outside its lists") {
    frontWindow().map { openText(of: $0).contains(wanted) } ?? false
  }

case "expect-rows":
  guard let wanted = Int(argument()) else { fail("expect-rows takes a number") }
  var seen = "no window"
  waitFor("\(wanted) rows", seen) {
    guard let window = frontWindow() else { return false }
    let count = messageRows(window).count
    seen = "there are \(count)"
    return count == wanted
  }

case "expect-closed":
  waitFor("the panel closed", "it is still there") { panel() == nil }

case "expect-front":
  // Frontmost alone is not enough: it stays true from the panel while the window it opens is not
  // there yet, and a key pressed then reaches no window.
  var seen = "another app is in front"
  waitFor("the app in front, with a window that has the keyboard", seen) {
    let app = application()
    let front = value(app, kAXFrontmostAttribute) as? Bool
    if front == nil { seen = "accessibility does not say which app is in front" }
    guard front == true else { return false }
    let focused = element(app, kAXFocusedWindowAttribute)
    seen = "the app is in front, its focused window is \(focused.map { "\(names($0))" } ?? "none")"
    return focused.flatMap { string($0, kAXSubroleAttribute) } == "AXStandardWindow"
  }

case "expect-no-window":
  var seen = ""
  waitFor("no window", seen) {
    let open = elements(application(), kAXWindowsAttribute)
    seen = "still open: \(open.map { names($0) })"
    return open.isEmpty
  }

case "shot":
  guard let window = frontWindow(), let area = frame(window) else { fail("no window to capture") }
  // The screen where the window is, not the window alone: glass and vibrancy as they are shown.
  let capture = Process()
  capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  capture.arguments = [
    "-x", "-R",
    "\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", argument(),
  ]
  do { try capture.run() } catch { fail("screencapture did not start: \(error)") }
  capture.waitUntilExit()
  guard capture.terminationStatus == 0 else { fail("screencapture failed") }
  if let look = environment["GUI_LOOK"] {
    let light = brightness(of: argument())
    guard (light > 0.5) == (look == "light") else {
      fail("expected a \(look) picture; its mean brightness is \(light)")
    }
  }

case "hover":
  hover(button(labelled: argument()))

case "expect-tooltip":
  let wanted = argument()
  var seen = ""
  waitFor("a tooltip saying '\(wanted)'", seen) {
    let windows = elements(application(), kAXWindowsAttribute)
    seen = "windows: \(windows.map { text(of: $0) })"
    // A tooltip is a window of its own without a button; the panel or History stays beside it.
    let tooltip = windows.contains { window in
      text(of: window).contains(wanted) && all(window) { role($0) == kAXButtonRole }.isEmpty
    }
    return tooltip && windows.count > 1
  }

case "appearance":
  // No permission to ask for, unlike System Events; running apps follow at once.
  typealias SetDark = @convention(c) (Bool) -> Void
  guard
    let skyLight = dlopen(
      "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
    let symbol = dlsym(skyLight, "SLSSetAppearanceThemeLegacy")
  else { fail("SkyLight has no way to set the appearance") }
  unsafeBitCast(symbol, to: SetDark.self)(argument() == "dark")
  usleep(2_000_000)

case "tree":
  print("frontmost: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")")
  var current = element(application(), kAXFocusedUIElementAttribute)
  while let next = current {
    print("focus chain: \(role(next)) \(names(next))")
    current = element(next, kAXParentAttribute)
  }
  walk(application()) { node, depth in
    let selected = (value(node, kAXSelectedAttribute) as? Bool) == true ? " SELECTED" : ""
    let focused = (value(node, kAXFocusedAttribute) as? Bool) == true ? " FOCUSED" : ""
    let sub = string(node, kAXSubroleAttribute).map { " (\($0))" } ?? ""
    print(
      String(repeating: "  ", count: depth) + role(node) + sub + " \(names(node))" + selected
        + focused)
  }

default:
  fail("unknown verb \(verb)")
}
