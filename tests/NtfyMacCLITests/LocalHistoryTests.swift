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

  @Test func withAnAddressTheLocalMessagesStayOut() async throws {
    let rig = try await rig(configured: true)
    #expect(await rig.run("ls", "--json").stdout == "[]\n")
  }
}
