import NtfyCore

/// Decides at launch between the welcome window and the permission prompt. A first launch without
/// a server shows the welcome, which explains notifications before macOS asks; the prompt waits
/// until the window closes. Every other launch asks at once.
@MainActor
public final class WelcomeLaunch {
  private let permission: NotificationPermissionFlow
  private let show: () -> Void

  public init(permission: NotificationPermissionFlow, show: @escaping () -> Void) {
    self.permission = permission
    self.show = show
  }

  /// - Parameters:
  ///   - dismissed: The welcome was closed once before.
  ///   - pipeline: What runs after startup; without a supervisor no server is configured.
  public func launched(dismissed: Bool, pipeline: PipelineHandles?) async {
    if !dismissed, let pipeline, pipeline.supervisor == nil {
      show()
    } else {
      await askOnce()
    }
  }

  public func welcomeClosed() async {
    await askOnce()
  }

  /// Shows the system prompt only while the system has not been asked yet.
  private func askOnce() async {
    await permission.refresh()
    await permission.requestAuthorization()
  }
}
