import Foundation
import NtfyCore
import NtfyTesting
import Testing

@Suite struct SupervisorNoTopicsTests {
  @Test func withoutATopicItWaitsAndConnectsOnceOneIsAdded() async {
    let topics = ScriptedTopicSource()
    let rig = SupervisorRig(topics: topics)
    let until = SupervisorRig.epoch.addingTimeInterval(60)
    await rig.supervisor.start()
    #expect(await rig.waitFor(.noTopics(until: until)))
    #expect(await rig.waitForSleepers(1))
    #expect(rig.stream.calls.isEmpty)

    await topics.setTopics(["alpha"])
    await rig.advance(60)
    #expect(await rig.waitForCalls(1))
    await rig.supervisor.stop()
  }

  @Test func theWaitDoesNotGrow() async {
    let topics = ScriptedTopicSource()
    let rig = SupervisorRig(topics: topics)
    await rig.supervisor.start()
    for attempt in 1...3 {
      let until = SupervisorRig.epoch.addingTimeInterval(Double(attempt) * 60)
      #expect(await rig.waitFor(.noTopics(until: until)))
      #expect(await rig.waitForSleepers(1))
      await rig.advance(60)
    }
    await rig.supervisor.stop()
  }

  @Test func losingEveryTopicWhileConnectedSaysSo() async {
    let rig = SupervisorRig()
    #expect(await rig.connect())
    await rig.topics.setTopics([])
    await rig.idle(for: 30 * 60)
    #expect(
      await rig.eventually {
        if case .noTopics = await rig.supervisor.currentStatus { return true }
        return false
      })
    #expect(await rig.supervisor.subscribedTopics.isEmpty)
    await rig.supervisor.stop()
  }
}
