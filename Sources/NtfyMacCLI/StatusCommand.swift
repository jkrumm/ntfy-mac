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
    let inbox = unknown ? nil : try await environment.openHistory()
    let history = try await historyStats(
      inbox, config: config, configReadable: !unreadable, now: now)
    let server = unknown ? nil : try await environment.configuredServer()
    // An address alone is not configured: the app's rule, as for the history key.
    var configured = false
    if server != nil { configured = try await environment.historyServer() != ServerOrigin.local }
    if server != nil { await noteUnreadableToken(environment, out) }
    let local = Set(config.extraTopics)
      .union(ConfigResolver.topics(from: environment.variables["NTFY_TOPICS"]) ?? [])
    var report = StatusReport(
      running: info != nil, appVersion: info?.appVersion, connection: info?.connection,
      configured: configured, server: server,
      topics: local.union(history.topics.map(\.topic)).sorted(), paused: pausedUntil != nil,
      pausedUntil: pausedUntil, permission: info?.permission,
      meeting: MeetingStatus(
        mode: config.meeting.mode, app: info?.meeting, settings: config.meeting, now: now),
      history: history,
      health: HealthStatus(HealthReadout(file: environment.paths.healthFile), now: now))
    report.configUnreadable = unreadable
    out.result(report, text: report.text())
    guard requireRunning, info == nil else { return }
    out.note("The ntfy-mac app is not running. Start it with: ntfy-mac start")
    throw ExitRequest(exit: .appUnavailable)
  }

  /// `configured` then rests on the address alone, so say it.
  private func noteUnreadableToken(_ environment: CLIEnvironment, _ out: Output) async {
    do throws(NtfyError) {
      _ = try await environment.secrets.serverTokenWithoutAsking()
    } catch {
      out.note(
        "Could not read the token from the Keychain without a dialog (\(error.cliMessage)). "
          + "Taken as saved for this server.")
    }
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

  /// nil for `inbox` is an empty history.
  private func historyStats(
    _ inbox: (any HistoryInbox)?, config: Config, configReadable: Bool, now: Date
  ) async throws -> HistoryStats {
    let since = now.addingTimeInterval(-GlanceCommand.defaultSince)
    guard let inbox else {
      let empty = Glance.make([], config: config, since: since, now: now)
      return HistoryStats([], config: config, glance: configReadable ? empty : nil)
    }
    let entries = try await inbox.entries(HistoryQuery(limit: 10_000))
    let glance =
      configReadable
      ? try await Glance.load(inbox, config: config, since: since, now: now) : nil
    return HistoryStats(entries, config: config, glance: glance)
  }
}
