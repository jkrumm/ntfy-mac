import Testing

@testable import NtfyAppLogic

/// The UI snapshot set is a review aid, but it must not silently miss a window or a settings
/// section: these tests fail when one is added without an entry in `SnapshotPlan`.
@Suite struct SnapshotPlanTests {
  private let specs = SnapshotPlan.specs

  @Test func everySettingsSectionIsDrawnAtBothSizes() {
    for section in SettingsSection.allCases {
      let sizes = specs.compactMap { spec -> WindowSize? in
        guard case .settings(section) = spec.target else { return nil }
        return WindowSize(spec.width, spec.height ?? 0)
      }
      #expect(sizes.contains(AppWindow.settings.defaultSize), "\(section) default size")
      #expect(sizes.contains(AppWindow.settings.minimumSize), "\(section) minimum size")
    }
  }

  @Test func everyWindowIsCovered() {
    let covered = Set(specs.compactMap(\.target.window))
    #expect(covered == Set(AppWindow.allCases))
    #expect(specs.contains { $0.target.window == nil }, "the popover")
  }

  @Test func theResizableWindowsAreDrawnAtDefaultAndMinimumSize() {
    for window in [AppWindow.history, .settings] {
      let sizes = Set(
        specs.filter { $0.target.window == window }.map { WindowSize($0.width, $0.height ?? 0) })
      #expect(sizes == [window.defaultSize, window.minimumSize], "\(window)")
    }
  }

  @Test func everyOnboardingStepAndPopoverStateIsDrawn() {
    for scenario in OnboardingScenario.allCases {
      #expect(specs.contains { $0.target == .onboarding(scenario) }, "\(scenario)")
    }
    #expect(Set(OnboardingScenario.allCases.map(\.step)) == Set(OnboardingModel.Step.allCases))
    for scenario in PopoverScenario.allCases {
      #expect(specs.contains { $0.target == .popover(scenario) }, "\(scenario)")
    }
    for scenario in HistoryScenario.allCases {
      #expect(specs.contains { $0.target == .history(scenario) }, "\(scenario)")
    }
  }

  @Test func fileNamesAreUniqueAndFollowTheScheme() {
    let names = specs.flatMap { spec in
      SnapshotAppearance.allCases.map { spec.fileName($0, renderedHeight: spec.height ?? 400) }
    }
    #expect(Set(names).count == names.count)
    #expect(Set(specs.map(\.id)).count == specs.count)
    for name in names {
      #expect(SnapshotSpec.isImageName(name), "\(name)")
    }
  }

  @Test func theSharesOfAllProcessesAreThePlanWithNothingTwice() throws {
    for count in [1, 6, specs.count + 1] {
      let shared = try (1...count).flatMap {
        try #require(SnapshotShard("\($0)/\(count)")).share(of: specs)
      }
      #expect(shared.count == specs.count, "\(count)")
      #expect(Set(shared) == Set(specs), "\(count)")
    }
  }

  @Test func aShardOutsideItsCountIsRefused() {
    for text in ["", "0/4", "5/4", "1/0", "1", "1/4/2", "a/b"] {
      #expect(SnapshotShard(text) == nil, "\(text)")
    }
  }

  @Test func otherFilesAreNotImageNames() {
    for name in ["history-dark.png", "menu-bar-light.png", "notes.md", "a-b-light-1x1.png.bak"] {
      #expect(!SnapshotSpec.isImageName(name), "\(name)")
    }
  }

  @Test func theBusyWeekIsDrawnAsThePopoverAndAtBothHistorySizes() {
    #expect(specs.contains { $0.target == .popover(.busy) }, "popover-busy")
    for size in [AppWindow.history.defaultSize, AppWindow.history.minimumSize] {
      let drawn = specs.contains {
        $0.target == .history(.busy) && $0.width == size.width && $0.height == size.height
      }
      #expect(drawn, "history-busy at \(size.width)x\(size.height)")
    }
  }

  @Test func releaseShotsAreTheSixPictures() {
    let shots = SnapshotPlan.releaseShots
    let names = shots.flatMap { shot in
      SnapshotAppearance.allCases.map { shot.fileName($0) }
    }
    #expect(
      names == [
        "panel-light.png", "panel-dark.png", "history-light.png", "history-dark.png",
        "question-light.png", "question-dark.png",
      ])
    for shot in shots {
      #expect(specs.contains(shot.spec), "\(shot.name)")
    }
  }

  @Test func windowSizesLeaveRoomAndTheMinimumIsSmaller() {
    for window in AppWindow.allCases {
      #expect(window.minimumSize.width <= window.defaultSize.width)
      #expect(window.minimumSize.height <= window.defaultSize.height)
    }
    #expect(
      AppWindow.history.defaultSize.width >= 980 && AppWindow.history.defaultSize.height >= 680)
    #expect(
      AppWindow.settings.defaultSize.width >= 760 && AppWindow.settings.defaultSize.height >= 560)
  }
}
