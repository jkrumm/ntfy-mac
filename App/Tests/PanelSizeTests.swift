import AppKit
import NtfyAppLogic
import SwiftUI
import Testing

/// The height the panel asks of its window.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct PanelSizeTests {
  @Test func aWindowThatProposesLittleStillGetsEveryRow() async throws {
    try await PanelHost.run(.open) { panel in
      let controller = NSHostingController(
        rootView: MenuBarContent(
          model: panel.world.app, windows: panel.world.windows,
          coordinator: WindowCoordinator(onClose: { _ in }, opening: { _ in }),
          updates: UpdateMenuModel(), close: {}))
      let width = MenuBarContent.width
      let roomy = controller.sizeThatFits(in: CGSize(width: width, height: 1000)).height
      let short = controller.sizeThatFits(in: CGSize(width: width, height: 120)).height
      #expect(short == roomy)
      #expect(short > 120)
    }
  }
}
