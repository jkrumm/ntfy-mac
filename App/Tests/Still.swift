import AppKit
import BasaltUITesting

extension HostedView {
  /// What the window shows, as VoiceOver finds it: a line for each element.
  var shown: [String] {
    var lines: [String] = []
    func walk(_ element: NSObject, _ depth: Int) {
      let parts = [
        "accessibilityRole", "accessibilityLabel", "accessibilityTitle", "accessibilityValue",
        "accessibilityFrame",
      ].map { key -> String in
        switch element.answer(key) {
        case nil: ""
        // A string, a number or a frame. Anything else prints its address, new at every read.
        case let value as NSString: value as String
        case let value as NSValue: "\(value)"
        case let value?: "\(type(of: value))"
        }
      }
      lines.append("\(depth) " + parts.joined(separator: "|"))
      let children = element.answer("accessibilityChildren") as? [NSObject] ?? []
      for child in children { walk(child, depth + 1) }
    }
    if let content = window.contentView { walk(content, 0) }
    return lines
  }

  /// Waits until what the window shows has stood still for a moment: the signal that a view that
  /// just appeared or changed is done. Something that keeps moving is taken as it is after 2 s.
  func settleUntilStill() async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(2)
    var last = shown
    var since = clock.now
    var same = 0
    while same < 3 || clock.now < since + .milliseconds(100), clock.now < deadline {
      try await settle(for: .milliseconds(20))
      let now = shown
      if now == last {
        same += 1
      } else {
        (last, since, same) = (now, clock.now, 0)
      }
    }
  }
}

extension NSObject {
  /// SwiftUI's accessibility elements answer the selectors without declaring the protocol.
  func answer(_ key: String) -> Any? {
    let selector = NSSelectorFromString(key)
    return responds(to: selector) ? value(forKey: key) : nil
  }
}
