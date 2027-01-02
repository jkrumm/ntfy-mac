import Foundation

/// Which look a UI snapshot is drawn in.
public enum SnapshotAppearance: String, Sendable, CaseIterable {
  case light, dark
}

/// The states of the menu bar panel that are reviewed.
public enum PopoverScenario: String, Sendable, CaseIterable {
  /// Nothing waits.
  case calm
  /// Open and new groups; `chosen` with one picked by key.
  case open, chosen
  /// Something open is older than a day.
  case older
  /// No connection for two minutes, and one that the server refuses.
  case offline, halted
  case paused
  /// The pause options are open.
  case options
  case presenting
  /// Back after hours without receiving.
  case gap
  /// macOS does not show the notifications.
  case blocked
  /// An action could not be saved.
  case failure
  /// Back after an absence that brought nothing new to act on.
  case away
  /// No server yet.
  case setup
  /// A server, but no topic to read.
  case noTopics
  /// Ten topics: a flood, a burst, an open outage and a question.
  case busy
  /// A question of this Mac, chosen by key: its buttons carry their numbers.
  case question
  /// The open panel with the tooltip of Done All, placed by hand: a picture drawn offscreen cannot
  /// show the tooltip's own window.
  case tooltip
}

/// The states of the welcome window that are reviewed.
public enum OnboardingScenario: String, Sendable, CaseIterable {
  /// The connect step with a token, and for a public topic.
  case connect, publicTopics
  /// The second step: before the click, arrived, refused, and without any topic.
  case see, arrived, refused, noTopics
  /// The tallest of each step: the server's longest answer to a connect, and a denied permission
  /// with a send that failed.
  case connectFailed, denied

  public var step: OnboardingModel.Step {
    switch self {
    case .connect, .publicTopics, .connectFailed: .connect
    case .see, .arrived, .refused, .noTopics, .denied: .see
    }
  }
}

/// The states of the History window that are reviewed.
public enum HistoryScenario: String, Sendable, CaseIterable {
  /// The urgent message with an attachment and actions is selected; its pane sits below the list.
  case selected
  /// Nothing is selected: no pane below the list, which fills the column.
  case all
  /// Priority, date and unread filters are on.
  case filtered
  /// A digest was clicked: only its messages, with the strip above the list.
  case digest
  /// The Open view with the urgent message selected.
  case open
  /// The same view with nothing left open.
  case nothingOpen
  /// The `selected` message after it was acknowledged: every element sits where it did there.
  case acknowledged
  /// A message with four sender actions: one done, one running, one a Mac cannot run.
  case senderActions
  /// A message with a very long title and body is selected.
  case long
  /// A long markdown message with headings, a list, a link and code, at the actual and the largest
  /// text size; and a message of one line.
  case formatted, largest, oneLine
  /// The filters hide every message.
  case noMatch
  case empty
  /// The history cannot be opened.
  case unavailable
  /// The New message popover: idle, sending and failed.
  case newMessage, sending, failed
  /// An action could not be saved: the strip above the list.
  case actionFailed
  /// The busy week: ten topics, a muted flood, a burst, both outages and a question.
  case busy
  /// A question of this Mac after it was answered.
  case answered
}

/// One image of the UI snapshot set: what is drawn and at which size. The app's snapshot build
/// draws every entry of `SnapshotPlan.specs` in both appearances; the plan is plain values so a
/// test can check that no window or settings section is missing from it.
public struct SnapshotSpec: Sendable, Hashable, Identifiable {
  public enum Target: Sendable, Hashable {
    case popover(PopoverScenario)
    case history(HistoryScenario)
    case settings(SettingsSection)
    case onboarding(OnboardingScenario)
    /// The Topics section with ten topics.
    case settingsTenTopics
    /// The Server section for public topics, without an account.
    case settingsPublicTopics

    /// The window this shows; nil for the popover.
    public var window: AppWindow? {
      switch self {
      case .popover: nil
      case .history: .history
      case .settings, .settingsTenTopics, .settingsPublicTopics: .settings
      case .onboarding: .onboarding
      }
    }

    /// The first part of the file name.
    public var surface: String {
      switch self {
      case .popover: "popover"
      case .history: "history"
      case .settings, .settingsTenTopics, .settingsPublicTopics: "settings"
      case .onboarding: "onboarding"
      }
    }

    /// The second part of the file name.
    public var state: String {
      switch self {
      case .popover(let scenario): scenario.rawValue
      case .history(let scenario): scenario.rawValue
      case .settings(let section): section.rawValue
      case .onboarding(let scenario): scenario.rawValue
      case .settingsTenTopics: "tenTopics"
      case .settingsPublicTopics: "publicTopics"
      }
    }
  }

  public let target: Target
  /// The content size. A nil height (the popover, the welcome) is as tall as the content.
  public let width: Int
  public let height: Int?

  public var id: String {
    "\(target.surface)-\(target.state)-\(width)x\(height.map(String.init) ?? "fit")"
  }

  public init(_ target: Target, width: Int, height: Int?) {
    self.target = target
    self.width = width
    self.height = height
  }

  public init(_ target: Target, size: WindowSize) {
    self.init(target, width: size.width, height: size.height)
  }

  /// `<surface>-<state>-<light|dark>-<WxH>.png`, with the height the image really has.
  public func fileName(_ appearance: SnapshotAppearance, renderedHeight: Int) -> String {
    "\(target.surface)-\(target.state)-\(appearance.rawValue)-\(width)x\(renderedHeight).png"
  }
}

extension SnapshotSpec {
  /// Whether a file name is one `fileName` writes; the harness deletes no other file.
  public static func isImageName(_ name: String) -> Bool {
    name.wholeMatch(of: /[A-Za-z]+-[A-Za-z]+-(light|dark)-\d+x\d+\.png/) != nil
  }
}

/// A picture each release carries as an asset, `<name>-<light|dark>.png`. The names are fixed:
/// links to `releases/latest/download/` use them.
public struct ReleaseShot: Sendable {
  public let name: String
  public let spec: SnapshotSpec

  public func fileName(_ appearance: SnapshotAppearance) -> String {
    "\(name)-\(appearance.rawValue).png"
  }
}

/// The part of the plan one of several drawing processes takes (`SNAP_SHARD=2/6`).
public struct SnapshotShard: Sendable, Hashable {
  public let number: Int
  public let count: Int

  /// Nil unless the text is `n/count` with 1 <= n <= count.
  public init?(_ text: String) {
    let parts = text.split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
    guard parts.count == 2, let number = parts[0], let count = parts[1], number >= 1,
      number <= count
    else { return nil }
    self.number = number
    self.count = count
  }

  /// Every `count`th entry, so the slow windows are spread over the processes.
  public func share<Element>(of entries: [Element]) -> [Element] {
    entries.enumerated().filter { $0.offset % count == number - 1 }.map(\.element)
  }
}

/// Every image of the UI snapshot set. Adding a surface or a state is one line here.
public enum SnapshotPlan {
  public static let popoverWidth = 360

  public static let specs: [SnapshotSpec] = popovers + histories + settings + onboarding

  /// What `SNAP_SET=release` draws, instead of `specs`. History is drawn with nothing selected.
  public static let releaseShots = [
    ReleaseShot(
      name: "panel", spec: SnapshotSpec(.popover(.open), width: popoverWidth, height: nil)),
    ReleaseShot(
      name: "history",
      spec: SnapshotSpec(.history(.all), size: AppWindow.history.defaultSize)),
    ReleaseShot(
      name: "question", spec: SnapshotSpec(.popover(.question), width: popoverWidth, height: nil)),
  ]

  private static let popovers = PopoverScenario.allCases.map {
    SnapshotSpec(.popover($0), width: popoverWidth, height: nil)
  }

  /// The log with a selection and without, the filtered one and the Open view, at both
  /// sizes; the other states at the default size.
  private static let histories: [SnapshotSpec] = {
    let window = AppWindow.history
    let both: [HistoryScenario] = [
      .selected, .acknowledged, .all, .filtered, .open, .busy,
    ]
    let defaultOnly: [HistoryScenario] = [
      .digest, .nothingOpen, .senderActions, .long, .formatted, .largest, .oneLine, .noMatch,
      .empty, .unavailable, .newMessage,
      .sending, .failed,
      .actionFailed, .answered,
    ]
    return both.flatMap { scenario in
      [window.defaultSize, window.minimumSize].map { SnapshotSpec(.history(scenario), size: $0) }
    } + defaultOnly.map { SnapshotSpec(.history($0), size: window.defaultSize) }
  }()

  /// Every section, and the two extra states, at the default and the minimum size.
  private static let settings =
    (SettingsSection.allCases.map(SnapshotSpec.Target.settings)
    + [.settingsTenTopics, .settingsPublicTopics])
    .flatMap { target in
      [AppWindow.settings.defaultSize, AppWindow.settings.minimumSize].map {
        SnapshotSpec(target, size: $0)
      }
    }

  private static let onboarding = OnboardingScenario.allCases.map {
    SnapshotSpec(.onboarding($0), width: AppWindow.onboarding.defaultSize.width, height: nil)
  }
}
