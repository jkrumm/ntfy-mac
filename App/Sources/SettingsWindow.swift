import NtfyAppLogic
import SwiftUI

/// The Settings window: a section list and the section's form. Every control writes at once; the
/// server address and token are the one place with an explicit "Test and save".
struct SettingsWindow: View {
  @Bindable var model: SettingsModel
  /// Where a request for a section (the History sidebar's "Topic Settings…") comes from.
  let windows: WindowRouter?
  @State private var section: SettingsSection

  init(model: SettingsModel, windows: WindowRouter? = nil, section: SettingsSection = .server) {
    self.model = model
    self.windows = windows
    _section = State(initialValue: section)
  }

  var body: some View {
    // Always shown: with the toggle gone, a collapsed sidebar could not be brought back.
    NavigationSplitView(columnVisibility: .constant(.all)) {
      List(selection: $section) {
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
          Label(notice, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.orange.opacity(0.12))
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
    if let requested = windows?.takeSettingsSection() { section = requested }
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
    case .actions: SettingsActionsSection(model: model)
    case .general: SettingsGeneralSection(model: model)
    }
  }
}
