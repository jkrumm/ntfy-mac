import BasaltCore
import NtfyAppLogic
import SwiftUI

/// The strips between the header and the list: what stops messages or alerts, what could not be
/// saved, what a calm return brought, a stretch without reception, and a new version.
struct MenuPanelNotices: View {
  let model: AppModel
  let updates: UpdateMenuModel
  let windows: WindowRouter
  /// Closes the panel, before a window opens from it.
  let close: @MainActor () -> Void

  var body: some View {
    VStack(spacing: 6) {
      connection
      if let problem = model.permission?.problems.first {
        strip(
          NoticeStrip(.warn, problem.hint) {
            Button("Settings") { open { windows.showSettings(section: .general) } }
              .macTooltip(Tooltips.permissionSettings)
          })
      }
      if let failure = model.actionFailure ?? model.presentingError {
        strip(NoticeStrip(.warn, failure))
      }
      if let away = model.awayLine {
        strip(NoticeStrip(.neutral, away))
      }
      if let gap = model.gapNotice {
        strip(
          NoticeStrip(.warn, gap) {
            Button("Dismiss") { model.dismissGapNotice() }
              .macTooltip(Tooltips.dismissNotice)
          })
      }
      if case .available(let version) = updates.state {
        strip(
          NoticeStrip(.neutral, "Version \(version) is available.") {
            Button("Update") { open { updates.check() } }
              .macTooltip(Tooltips.update)
          })
      }
    }
  }

  @ViewBuilder private var connection: some View {
    if let problem = model.receptionProblem {
      strip(
        NoticeStrip(.bad, problem.text) {
          switch problem.remedy {
          case .reconnect:
            Button("Reconnect") { Task { await model.reconnect() } }
              .macTooltip(Tooltips.reconnect)
          case .settings:
            Button("Settings") { open { windows.showSettings(section: .server) } }
              .macTooltip(Tooltips.serverSettings)
          case nil: EmptyView()
          }
        })
    } else if model.connection == .notConfigured {
      strip(
        NoticeStrip(.neutral, "Connect a server to get its messages.") {
          Button("Set Up…") { open { windows.showOnboarding() } }
            .macTooltip(Tooltips.setUp)
        })
    }
  }

  private func open(_ window: () -> Void) {
    close()
    window()
  }

  private func strip(_ notice: some View) -> some View {
    notice
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .padding(.horizontal, 6)
      .padding(.bottom, 6)
  }
}
