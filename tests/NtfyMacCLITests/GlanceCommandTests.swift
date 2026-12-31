import Foundation
import NtfyCore
import NtfyPlatform
import Testing

@testable import NtfyMacCLI

@Suite struct GlanceCommandTests {
  private let hour: TimeInterval = 3600

  private func groups(_ report: [String: Any], _ key: String) throws -> [[String: Any]] {
    try #require(report[key] as? [[String: Any]])
  }

  @Test func theDocumentCarriesTheGroupsWithoutTheBodies() async throws {
    let rig = CLIRig()
    let approve = MessageAction(
      kind: .http, label: "Approve", url: URL(string: "https://hook.test/secret-path"),
      headers: ["Authorization": "secret-header"], body: "secret-body")
    _ = try await rig.store.append(
      NtfyMessage(
        id: "a1", topic: "alerts", time: rig.clock.now(), title: "Deploy?",
        body: "v2 is ready\nsecond-line", priority: .high, actions: [approve]))
    await rig.add("old", id: "o1", title: "Renew", priority: 5, age: 30 * hour)
    await rig.add("builds", id: "b1", title: "Build 9", age: 60)
    await rig.add("kuma", id: "d1", title: "shop Down [Uptime-Kuma]", priority: 5, age: 120)
    await rig.add("kuma", id: "u1", title: "shop Up [Uptime-Kuma]", age: 60)

    let result = await rig.run("glance", "--json")
    #expect(result.exit == .success)
    let report = try result.json()
    #expect(
      Set(report.keys) == [
        "verdict", "asOf", "since", "open", "older", "recovered", "rest", "gap", "newCount",
      ])
    #expect(report["verdict"] as? String == "1 open")
    #expect(report["older"] as? Int == 1)
    #expect(report["newCount"] as? Int == 1)
    #expect(report["gap"] is NSNull)
    let open = try #require(try groups(report, "open").first)
    #expect(open["title"] as? String == "Deploy?")
    #expect(open["line"] as? String == "v2 is ready")
    #expect(open["priority"] as? Int == 4)
    #expect(open["state"] as? String == "open")
    #expect(open["messages"] as? [String] == ["a1"])
    #expect(open["actions"] as? [[String: String]] == [["label": "Approve", "kind": "http"]])
    #expect(try groups(report, "recovered").map { $0["title"] as? String } == ["shop"])
    #expect(try groups(report, "rest").map { $0["topic"] as? String } == ["builds"])
    #expect(!result.stdout.contains("secret"))
    #expect(!result.stdout.contains("second-line"))
    #expect(await rig.app.calls.isEmpty)
  }

  @Test func theTextLeadsWithTheVerdict() async throws {
    let rig = CLIRig()
    await rig.add(id: "a1", body: "full", title: "Disk", priority: 5, age: 60)
    await rig.add(id: "a2", body: "full", title: "Disk", priority: 5, age: 30)
    await rig.add(id: "o1", title: "Renew", priority: 5, age: 30 * hour)
    let lines = await rig.run("glance").stdoutLines
    #expect(lines.first == "1 open")
    #expect(lines.contains { $0.hasPrefix("1 older") })
    #expect(lines.contains("Open"))
    #expect(lines.contains { $0.hasSuffix("alerts  p5  Disk (2x): full") })
  }

  @Test func sinceNarrowsWhatArrived() async throws {
    let rig = CLIRig()
    await rig.add(id: "n1", title: "New", age: 60)
    await rig.add(id: "p1", title: "Past", age: 3 * hour)
    let all = try await rig.run("glance", "--json").json()
    #expect(try groups(all, "rest").count == 2)
    let recent = try await rig.run("glance", "--since", "2h", "--json").json()
    #expect(try groups(recent, "rest").map { $0["title"] as? String } == ["New"])
    #expect(await rig.run("glance", "--since", "soon").exit == .usage)
  }

  @Test func theAppsLastGapIsShownWhenItEndedInTheWindow() async throws {
    let rig = CLIRig()
    let now = rig.clock.now()
    var record = HealthRecord()
    record.lastGap = HealthGap(
      from: now.addingTimeInterval(-5 * hour), to: now.addingTimeInterval(-2 * hour), caughtUp: 1)
    let url = FileHealthStore.defaultURL(applicationSupport: rig.paths.applicationSupport)
    try FileHealthStore(url: url).save(record)

    let inside = try await rig.run("glance", "--since", "3h", "--json").json()
    #expect((inside["gap"] as? [String: String])?.keys.sorted() == ["end", "start"])
    let after = try await rig.run("glance", "--since", "1h", "--json").json()
    #expect(after["gap"] is NSNull)

    try Data("{ not json".utf8).write(to: url)
    let broken = await rig.run("glance", "--json")
    #expect(broken.exit == .success)
    #expect(broken.stderr.contains("health record not read"))
    #expect(try String(contentsOf: url, encoding: .utf8) == "{ not json")
  }

  @Test func withoutSinceItStartsAtTheLastLook() async throws {
    let rig = CLIRig()
    var record = HealthRecord()
    record.lastLook = rig.clock.now().addingTimeInterval(-2 * hour)
    let url = FileHealthStore.defaultURL(applicationSupport: rig.paths.applicationSupport)
    try FileHealthStore(url: url).save(record)
    await rig.add(id: "n1", title: "New", age: 60)
    await rig.add(id: "p1", title: "Past", age: 3 * hour)
    let report = try await rig.run("glance", "--json").json()
    #expect(try groups(report, "rest").map { $0["title"] as? String } == ["New"])
  }

  @Test func noDatabaseIsAnEmptyGlance() async throws {
    var rig = CLIRig()
    rig.historyAbsent = true
    let result = await rig.run("glance", "--json")
    #expect(result.exit == .success)
    let report = try result.json()
    #expect(report["verdict"] as? String == "Nothing needs you")
    #expect(try groups(report, "open").isEmpty)
    #expect(report["older"] as? Int == 0)
  }

  @Test func anUnreadableHistoryIsAnError() async throws {
    let rig = CLIRig()
    await rig.store.setReadFailure(.storage("broken"))
    let result = await rig.run("glance", "--json")
    #expect(result.exit == .runtime)
    #expect(result.stdout.contains("\"code\":\"storage\""))
  }
}
