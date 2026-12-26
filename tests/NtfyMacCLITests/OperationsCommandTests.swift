import Foundation
import NtfyCore
import Testing

@testable import NtfyMacCLI

@Suite struct OperationsCommandTests {
  // MARK: logs

  @Test func logsShowTheAppSubsystem() async {
    let rig = CLIRig()
    let result = await rig.run("logs")
    #expect(result.exit == .success)
    #expect(
      await rig.processes.runs == [
        .init(
          executable: "/usr/bin/log",
          arguments: [
            "show", "--predicate", "subsystem == \"com.jkrumm.ntfy-mac\"", "--info", "--last", "1h",
          ])
      ])
  }

  @Test func logsErrorFiltersAndJSONSelectsNDJSON() async {
    let rig = CLIRig()
    _ = await rig.run("logs", "--error", "--last", "30m", "--json")
    let arguments = await rig.processes.runs.first?.arguments ?? []
    #expect(
      arguments.contains(
        "subsystem == \"com.jkrumm.ntfy-mac\" AND (messageType == error OR messageType == fault)"))
    #expect(arguments.suffix(2) == ["--style", "ndjson"])
    #expect(arguments.contains("30m"))
  }

  @Test func followStreams() async {
    let rig = CLIRig()
    _ = await rig.run("logs", "--follow")
    #expect(await rig.processes.runs.first?.arguments.first == "stream")
  }

  @Test(arguments: [["--last", "soon"], ["--last", "5"], ["--follow", "--last", "1h"]])
  func badWindowsAreUsageErrors(extra: [String]) async {
    #expect(await CLIRig().run(["logs"] + extra).exit == .usage)
  }

  // MARK: sounds

  @Test func soundsPlayEachMatchingSound() async {
    let rig = CLIRig()
    let result = await rig.run("sounds", "PO")
    #expect(result.exit == .success)
    #expect(result.stdout == "Playing: Pop\n")
    let runs = await rig.processes.runs
    #expect(runs.map(\.executable) == ["/usr/bin/afplay"])
    #expect(runs.first?.arguments.first?.hasSuffix("sounds/Pop.aiff") == true)
  }

  @Test func soundsJSONListsNamesWithoutPlaying() async throws {
    let rig = CLIRig()
    let result = await rig.run("sounds", "--json")
    #expect(try result.json()["sounds"] as? [String] == ["Ping", "Pop", "Sosumi", "Tink"])
    #expect(await rig.processes.runs.isEmpty)
  }

  @Test func soundsWithoutAMatchFails() async {
    let result = await CLIRig().run("sounds", "zzz")
    #expect(result.exit == .runtime)
    #expect(result.stderr.contains("No sound matching"))
  }

  // MARK: start and version

  @Test func startDoesNothingWhenTheAppRuns() async {
    let rig = CLIRig()
    let result = await rig.run("start")
    #expect(result.stdout.contains("already running"))
    #expect(await rig.app.calls.map(\.launch) == [false])
  }

  @Test func startLaunchesAnAppThatIsDown() async {
    // The first ping (no launch) finds nothing; the second may launch.
    let rig = CLIRig(app: FakeApp(failure: .appUnavailable))
    let result = await rig.run("start")
    #expect(result.exit == .appUnavailable)
    #expect(await rig.app.calls.map(\.launch) == [false, true])
  }

  @Test func versionPrintsTheBanner() async throws {
    let rig = CLIRig()
    #expect(await rig.run("version").stdout == "ntfy-mac \(Version.current)\n")
    #expect(try await rig.run("version", "--json").json()["version"] as? String == Version.current)
  }
}
