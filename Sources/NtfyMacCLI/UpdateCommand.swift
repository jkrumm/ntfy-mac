import ArgumentParser
import Foundation
import NtfyCore
import NtfyIPC

struct UpdateCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "update",
    abstract: "Update ntfy-mac to the latest release (the app's own updater).",
    discussion: """
      Asks the running app (started if needed) to update itself: --check only looks, without any
      window; without it the app opens its own update prompt and the command returns at once. A
      development build, one signed by another team than the first signed install, and
      NTFY_MAC_NO_SELF_UPDATE=1 all leave updating off; the command then says why and exits 0.
      An app from before this command exists answers with the error code app-outdated.
      """)

  @Flag(name: .long, help: "Only report whether a newer release exists; install nothing.")
  var check = false
  @OptionGroup var output: OutputOptions

  private struct Report: Encodable {
    let channel: String
    let current: String
    let latest: String?
    let updateAvailable: Bool
    /// Why updating is not possible: `unsigned`, `disabled` or `team-mismatch`. A running app of
    /// another version can send one this build does not know; it is passed on as it is.
    let reason: String?
    /// The app was asked to run its update flow.
    let started: Bool
  }

  /// The app does the work (Sparkle lives there); this only asks and reports.
  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    guard environment.variables["NTFY_MAC_NO_SELF_UPDATE"] != "1" else {
      report(
        UpdateStatus(channel: .direct, reason: .disabled), started: false, out)
      return
    }
    let request = Request(
      id: UUID().uuidString, command: .update, update: UpdatePayload(check: check))
    let response = try await environment.app.send(request, launch: true)
    if response.status == .error, response.code == .badRequest,
      response.message == IPC.invalidFrameMessage
    {
      throw CLIFailure.runtime(
        "app-outdated",
        "The running ntfy-mac app is too old to update itself. Quit it and run: ntfy-mac start")
    }
    guard let payload = try response.requireSuccess()?.update else {
      throw CLIFailure.runtime("invalid-response", "The app sent no update status.")
    }
    let reason = payload.reason.flatMap(UpdateUnavailableReason.init(rawValue:))
    report(
      UpdateStatus(
        channel: .direct, currentVersion: payload.currentVersion,
        latestVersion: payload.latestVersion, updateAvailable: payload.updateAvailable,
        reason: reason),
      started: !check && payload.reason == nil, reportedByApp: true,
      unknownReason: reason == nil ? payload.reason : nil, out)
  }

  private func report(
    _ status: UpdateStatus, started: Bool, reportedByApp: Bool = false,
    unknownReason: String? = nil, _ out: Output
  ) {
    let current = status.currentVersion
    let text: String
    if let unknownReason {
      text =
        "The running app cannot update itself, for a reason this command version does not know "
        + "(\(unknownReason)). Quit the running app, then run: ntfy-mac start"
    } else if let reason = status.reason {
      text = Self.explanation(of: reason, reportedByApp: reportedByApp)
    } else if started {
      text = "Asked the app to update; follow the prompt in the app (current: \(current))."
    } else if status.updateAvailable {
      let latest = status.latestVersion.map { " \($0)" } ?? ""
      text = "Update available:\(latest) (current: \(current)). Run: ntfy-mac update"
    } else {
      text = "Up to date (\(current))"
    }
    out.result(
      Report(
        channel: status.channel.rawValue, current: current, latest: status.latestVersion,
        updateAvailable: status.updateAvailable,
        reason: status.reason?.rawValue ?? unknownReason,
        started: started),
      text: text)
  }

  private static func explanation(
    of reason: UpdateUnavailableReason, reportedByApp: Bool
  ) -> String {
    switch reason {
    case .unsigned:
      "This build is not signed with a Developer ID (a development build), so it cannot "
        + "update itself. Install a release."
    case .disabled:
      // The app sends the same reason for both causes.
      reportedByApp
        ? "Self-update is off: NTFY_MAC_NO_SELF_UPDATE=1 is set for the app, or the recorded "
          + "team could not be read or saved."
        : "Self-update is turned off (NTFY_MAC_NO_SELF_UPDATE=1). Unset it to update."
    case .teamMismatch:
      "This build is signed by a different team than the first signed install, so it will "
        + "not update itself. Reinstall from the official release."
    }
  }
}
