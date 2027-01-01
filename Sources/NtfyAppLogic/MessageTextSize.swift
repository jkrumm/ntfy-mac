import Foundation

/// The size of a message's text, five steps around the system's. Kept across launches.
public struct MessageTextSize: Equatable, Sendable {
  private static let scales = [0.85, 1, 1.25, 1.5, 2]
  private static let actualStep = 1
  private static let key = "history.textSize"

  public private(set) var step: Int

  public static let actual = MessageTextSize(step: actualStep)
  public static let largest = MessageTextSize(step: scales.count - 1)

  private init(step: Int) {
    self.step = min(max(step, 0), Self.scales.count - 1)
  }

  /// The stored size; the actual one when none is.
  public init(defaults: UserDefaults?) {
    self.init(step: defaults?.object(forKey: Self.key) as? Int ?? Self.actualStep)
  }

  public func save(to defaults: UserDefaults?) {
    defaults?.set(step, forKey: Self.key)
  }

  /// What the text is multiplied by.
  public var scale: Double { Self.scales[step] }

  public var bigger: MessageTextSize { MessageTextSize(step: step + 1) }
  public var smaller: MessageTextSize { MessageTextSize(step: step - 1) }
}
