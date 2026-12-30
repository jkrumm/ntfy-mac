import Foundation
import NtfyCore
import NtfyTesting
import Testing

@testable import NtfyClient

/// The supervisor over the real stream and poller: a rejected token never turns into a
/// connection without one.
@Suite struct RejectedTokenTests {
  @Test func aRejectedTokenHaltsAndIsNeverRetriedWithoutIt() async {
    let base = StubURLProtocol.register(Stub(status: 401))
    let session = StubURLProtocol.session()
    let clock = FakeClock()
    let supervisor = StreamSupervisor(
      ports: StreamSupervisor.Ports(
        stream: URLSessionMessageStream(base: base, token: "tk_old", session: session),
        poller: NtfyPoller(base: base, token: "tk_old", session: session),
        topics: ScriptedTopicSource(topics: ["alpha"]), cursor: InMemoryCursorStore("c0"),
        history: InMemoryHistoryStore(), delivery: RecordingDelivery(),
        systemEvents: ManualSystemEvents(), clock: clock),
      options: StreamSupervisor.Options())
    await supervisor.start()
    #expect(await eventually { await supervisor.currentStatus == .halted(.unauthorized) })
    let before = StubURLProtocol.requests(for: base).count
    clock.advance(by: .seconds(86_400))
    for _ in 0..<3000 { await Task.yield() }
    let requests = StubURLProtocol.requests(for: base)
    #expect(before > 0 && requests.count == before)
    for request in requests {
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tk_old")
    }
    #expect(await supervisor.currentStatus == .halted(.unauthorized))
    await supervisor.stop()
  }
}
