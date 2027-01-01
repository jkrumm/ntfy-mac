import BasaltCore
import NtfyAppLogic
import SwiftUI

/// The Settings window: a section list and the section's form. Every control writes at once; the
/// server address and token are the one place with an explicit "Test and save".
struct SettingsWindow: View {
  @Bindable var model: SettingsModel
  /// Where a request for a section (the History sidebar's "Topic Settings…") comes from.
  let windows: WindowRouter?
  /// The section used last, which the window opens at.
  @AppStorage("settings.section") private var lastSection: String?
  /// What was asked for or picked in this window; it wins over the stored one.
  @State private var chosen: SettingsSection?

  init(model: SettingsModel, windows: WindowRouter? = nil, section: SettingsSection? = nil) {
    self.model = model
    self.windows = windows
    _chosen = State(initialValue: section)
  }

  private var section: SettingsSection { chosen ?? .restored(from: lastSection) }

  private func select(_ section: SettingsSection) {
    chosen = section
    lastSection = section.rawValue
  }

  var body: some View {
    // Always shown: with the toggle gone, a collapsed sidebar could not be brought back.
    NavigationSplitView(columnVisibility: .constant(.all)) {
      List(selection: Binding(get: { section }, set: { select($0) })) {
        ForEach(SettingsSection.allCases) { section in
          Label(section.title, systemImage: section.symbol)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .tag(section)
        }
      }
      .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
      .toolbar(removing: .sidebarToggle)
    } detail: {
      VStack(spacing: 0) {
        if let notice = model.notice {
          NoticeStrip(.warn, notice)
        }
        detail
      }
      .navigationTitle(section.title)
    }
    .frame(minWidth: CGFloat(minimum.width), minHeight: CGFloat(minimum.height))
    .task {
      model.start()
      applyPendingSection()
    }
    .onChange(of: windows?.pendingSettingsSection) { applyPendingSection() }
    .onDisappear { model.stop() }
  }

  private func applyPendingSection() {
    if let requested = windows?.takeSettingsSection() { select(requested) }
  }

  private var minimum: WindowSize { AppWindow.settings.minimumSize }

  @ViewBuilder private var detail: some View {
    switch section {
    case .server: SettingsServerSection(model: model)
    case .topics: SettingsTopicsSection(model: model)
    case .sounds: SettingsSoundsSection(model: model)
    case .reAlert: SettingsReAlertSection(model: model)
    case .quietHours: SettingsQuietHoursSection(model: model)
    case .meetings: SettingsMeetingsSection(model: model)
    case .summary: SettingsSummarySection(model: model)
    case .general: SettingsGeneralSection(model: model)
    }
  }
}
