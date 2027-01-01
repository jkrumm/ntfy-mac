import Foundation

/// Which times of a group the message pane shows. A small group shows each one; a longer one fits
/// one line: the first, the last and the shown message's, with every message behind a menu.
public struct HistoryTimes: Sendable, Hashable {
  /// The longest group that still shows every time.
  public static let listedLimit = 5

  /// Oldest first, never empty.
  public let all: [MessageRow]
  /// The message in the pane.
  public let shown: MessageRow

  public var isSummed: Bool { all.count > Self.listedLimit }
  public var first: MessageRow { all.first ?? shown }
  public var last: MessageRow { all.last ?? shown }

  public init(of group: HistoryRow, shown key: MessageKey) {
    all = group.messages.reversed()
    shown = group.messages.first { $0.key == key } ?? group.newest
  }
}
