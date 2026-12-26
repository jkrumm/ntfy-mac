import Foundation
import NtfyCore
import NtfyStore
import Testing

@testable import NtfyMacCLI

/// What the app stores before a server is set up, read back through the real database.
@Suite struct LocalHistoryTests {
  private func rig(configured: Bool) async throws -> CLIRig {
    var rig = CLIRig(configured: configured, app: FakeApp(failure: .appUnavailable))
    let database = rig.paths.databaseURL
    rig.adjust = { $0.history = SQLiteHistoryOpener(database: database) }
    let store = try SQLiteHistoryStore.open(
      at: database, server: ServerOrigin.local, clock: rig.clock)
    let message = NtfyMessage(
      id: "l1", topic: "local", time: rig.clock.now(), title: nil, body: "built",
      priority: .default, tags: [])
    _ = try await store.append(message)
    try store.close()
    return rig
  }

  @Test func withoutAnAddressTheLocalMessagesAreListedAndCounted() async throws {
    let rig = try await rig(configured: false)
    #expect(await rig.run("ls", "--json").stdout.contains("\"l1\""))
    let report = try await rig.run("status", "--json").json()
    #expect(report["configured"] as? Bool == false)
    #expect(report["server"] is NSNull)
    #expect((report["history"] as? [String: Any])?["total"] as? Int == 1)
  }

  /// The app counts a URL without a token as not configured and stores under `local`.
  @Test func withAnAddressButNoTokenTheLocalMessagesAreListed() async throws {
    var rig = try await rig(configured: false)
    rig.variables["NTFY_URL"] = CLIRig.serverURL
    #expect(await rig.run("ls", "--json").stdout.contains("\"l1\""))
    let report = try await rig.run("status", "--json").json()
    #expect(report["configured"] as? Bool == false)
    #expect(report["server"] as? String == CLIRig.serverURL)
    #expect((report["history"] as? [String: Any])?["total"] as? Int == 1)
    #expect(await rig.run("status").stdout.contains("not configured: no token"))
  }

  @Test(arguments: [true, false])
  func aTokenKeepsTheLocalMessagesOut(fromEnvironment: Bool) async throws {
    var rig = try await rig(configured: false)
    rig.variables["NTFY_URL"] = CLIRig.serverURL
    if fromEnvironment {
      rig.variables["NTFY_TOKEN"] = "tk_env"
    } else {
      await rig.secrets.setToken("tk_keychain")
    }
    #expect(await rig.run("ls", "--json").stdout == "[]\n")
    let report = try await rig.run("status", "--json").json()
    #expect(report["configured"] as? Bool == true)
  }

  @Test func withAnAddressTheLocalMessagesStayOut() async throws {
    let rig = try await rig(configured: true)
    #expect(await rig.run("ls", "--json").stdout == "[]\n")
  }
}
