import ArgumentParser
import Foundation
import NtfyCore
import NtfyIPC

struct StatusCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "status", abstract: "Show the connection, pause, permissions and history counts.",
    discussion: """
      Asks the running app without starting it; if it is down, running is false and everything the
      files know (config, history) is still reported, with exit 0. --require-running exits 4
      instead when the app is not running. With --json every key is always present.
      """)

  @Flag(name: .long, help: "Exit 4 when the app is not running.") var requireRunning = false
  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let info = await appStatus(environment, out)
    var config = Config()
    var unreadable = false
    do throws(NtfyError) {
      config = try await environment.config.loadChecked()
    } catch {
      unreadable = true
      out.note(
        "Could not read \(environment.paths.configFile.path): \(error.cliMessage). "
          + "Check it with: ntfy-mac doctor")
    }
    let now = environment.clock.now()
    let filePause = config.pausedUntil.flatMap { $0 > now ? $0 : nil }
    let pausedUntil = info?.pausedUntil ?? filePause
    // Without NTFY_URL nothing else names the server, and asking for it would end the command.
    let unknown = unreadable && environment.serverVariable == nil
    let history = unknown ? .empty : try await historyStats(environment)
    let server = unknown ? nil : try await environment.configuredServer()
    // An address alone is not configured: the app's rule, as for the history key.
    var configured = false
    if server != nil { configured = try await environment.historyServer() != ServerOrigin.local }
    let local = Set(config.extraTopics)
      .union(ConfigResolver.topics(from: environment.variables["NTFY_TOPICS"]) ?? [])
    var report = StatusReport(
      running: info != nil, appVersion: info?.appVersion, connection: info?.connection,
      configured: configured, server: server,
      topics: local.union(history.topics.map(\.topic)).sorted(), paused: pausedUntil != nil,
      pausedUntil: pausedUntil, permission: info?.permission,
      meeting: MeetingStatus(
        mode: config.meeting.mode, app: info?.meeting, settings: config.meeting, now: now),
      history: history)
    report.configUnreadable = unreadable
    out.result(report, text: report.text())
    guard requireRunning, info == nil else { return }
    out.note("The ntfy-mac app is not running. Start it with: ntfy-mac start")
    throw ExitRequest(exit: .appUnavailable)
  }

  /// The app's answer, nil when it is not running or does not answer sensibly.
  private func appStatus(_ environment: CLIEnvironment, _ out: Output) async -> StatusResult? {
    do {
      let request = Request(id: UUID().uuidString, command: .status)
      let response = try await environment.app.send(request, launch: false)
      return try response.requireSuccess()?.status
    } catch NtfyError.appUnavailable, NtfyError.appTimedOut {
      return nil
    } catch {
      out.note("Could not read the app's status: \(ErrorReport(error).message)")
      return nil
    }
  }

  private func historyStats(_ environment: CLIEnvironment) async throws -> HistoryStats {
    guard let inbox = try await environment.openHistory() else { return .empty }
    let entries = try await inbox.entries(HistoryQuery(limit: 10_000))
    return HistoryStats(entries)
  }
}
