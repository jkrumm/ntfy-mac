import Foundation
import NtfyCore
import Testing

@testable import NtfyMacCLI

@Suite struct TopicScriptCommandTests {
  private func script(_ rig: CLIRig, mode: Int = 0o700) throws -> String {
    try rig.scratch.write("#!/bin/sh\n", to: "on-build")
    let path = rig.scratch.file("on-build").path
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
    return path
  }

  private func set(_ rig: CLIRig, _ path: String) async -> RunResult {
    await rig.run("config", "topic", "set", "builds", "--run", path)
  }

  @Test func setStoresThePathAndTheServerAndNoneRemovesBoth() async throws {
    let rig = CLIRig()
    let path = try script(rig)
    let result = await set(rig, path)
    #expect(result.exit == .success, "\(result.stderr)")
    #expect(result.stdout.contains("runs \(path)"))
    #expect(
      await rig.config.load().topicSettings["builds"]
        == TopicSettings(run: path, runOrigin: "https://ntfy.test"))
    #expect(await set(rig, "none").exit == .success)
    #expect(await rig.config.load().topicSettings.isEmpty)
  }

  @Test func aRelativePathAndAFileOthersMayWriteAreRefused() async throws {
    let rig = CLIRig()
    let relative = await set(rig, "bin/on-build")
    #expect(relative.exit == .runtime)
    #expect(relative.stderr.contains("not absolute"))
    let open = await set(rig, try script(rig, mode: 0o722))
    #expect(open.exit == .runtime)
    #expect(open.stderr.contains("writable by group or others"))
    #expect(await rig.config.load().topicSettings.isEmpty)
  }

  @Test func anAnonymousServerIsRefused() async throws {
    let rig = CLIRig(configured: false)
    await rig.config.save(Config(url: CLIRig.serverURL, anonymous: true))
    let result = await set(rig, try script(rig))
    #expect(result.exit == .runtime)
    #expect(result.stderr.contains("without a token"))
    #expect(await rig.config.load().topicSettings.isEmpty)
  }

  @Test func doctorWarnsAboutAScriptThatMayNoLongerRun() async throws {
    let rig = CLIRig()
    let path = try script(rig)
    _ = await set(rig, path)
    try FileManager.default.removeItem(atPath: path)
    let result = await rig.run("doctor")
    #expect(result.stdout.contains("cannot read the script"))
  }
}
