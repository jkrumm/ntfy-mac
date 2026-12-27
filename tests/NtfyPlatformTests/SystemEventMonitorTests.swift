import NtfyCore
import NtfyPlatform
import Testing

@Suite struct SystemEventMonitorTests {
  @Test func theFirstEventIsTheCurrentNetworkState() async {
    var iterator = SystemEventMonitor().events().makeAsyncIterator()
    let first = await iterator.next()
    guard case .pathChanged? = first else {
      Issue.record("expected the initial pathChanged, got \(String(describing: first))")
      return
    }
  }
}
