import AppKit
import BasaltCore
import NtfyAppLogic
import NtfyCore
import SwiftUI

/// The notification permission: what macOS says, what is wrong, and the way to fix it. It checks
/// again whenever the app becomes active, because the user fixes it in System Settings.
struct PermissionStatusView: View {
  let flow: NotificationPermissionFlow

  private static let activation = NotificationCenter.default.publisher(
    for: NSApplication.didBecomeActiveNotification)

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      StatusLabel(kind, headline)
      ForEach(
        flow.problems.filter { $0 != .scheduledSummary && $0 != .timeSensitiveOff }, id: \.code
      ) { problem in
        Text(problem.hint)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let warning = flow.scheduledSummaryWarning {
        StatusLabel(.warn, warning)
      }
      if let warning = flow.timeSensitiveWarning {
        StatusLabel(.warn, warning)
      }
      HStack {
        if flow.canRequest {
          Button("Allow notifications") { Task { await flow.requestAuthorization() } }
            .disabled(flow.isRequesting)
            .macTooltip(Tooltips.allowNotifications(enabled: !flow.isRequesting))
        }
        if flow.needsSystemSettings || flow.scheduledSummaryWarning != nil
          || flow.timeSensitiveWarning != nil
        {
          Button("Open Notification Settings") { Task { await flow.openSystemSettings() } }
            .macTooltip(Tooltips.openNotificationSettings)
        }
      }
    }
    .task { await flow.refresh() }
    .onReceive(Self.activation) { _ in Task { await flow.refresh() } }
  }

  private var headline: String {
    guard let permission = flow.permission else { return "Checking" }
    switch permission.authorization {
    case .notDetermined: return "Not asked yet"
    case .denied: return "Notifications are off for ntfy-mac"
    case .authorized, .provisional, .ephemeral:
      return permission.isUsable ? "Notifications are allowed" : "Notifications are not visible"
    }
  }

  private var kind: StatusKind {
    guard let permission = flow.permission else { return .neutral }
    if !permission.isUsable {
      return permission.authorization == .notDetermined ? .neutral : .bad
    }
    return flow.problems.isEmpty ? .good : .warn
  }
}
