import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

@MainActor @Suite struct HistoryModelAcknowledgePolicyTests {
  @Test func onlyMessagesAtTheReAlertMinimumNeedAnAcknowledgement() async {
    let rig = HistoryModelRig()
    await rig.add("normal", priority: .default)
    await rig.add("high", priority: .high)
    await rig.add("urgent", priority: .max)
    await rig.start()
    let pending = rig.model.rows.filter { rig.model.canAcknowledge($0) }.map(\.key.id)
    #expect(pending == ["urgent"])
    // The sidebar's urgent marker follows the same threshold, so it can always be cleared.
    #expect(rig.model.urgentTopics == ["alerts"])
    await rig.model.acknowledge(MessageKey(topic: "alerts", id: "urgent"))
    #expect(rig.model.rows.allSatisfy { !rig.model.canAcknowledge($0) })
    #expect(rig.model.urgentTopics.isEmpty)
    rig.model.stop()
  }

  @Test func theThresholdFollowsTheConfiguredMinimum() async {
    let rig = HistoryModelRig(pipeline: PipelineFixture(config: Config(reAlertMinPriority: 4)))
    await rig.add("high", priority: .high)
    await rig.start()
    #expect(rig.model.canAcknowledge(rig.model.rows[0]))
    rig.model.stop()
  }

  @Test func aPriorityFiveQuestionIsPendingInHistoryExactlyWhereItsNotificationOffersAcknowledge()
    async throws
  {
    let rig = HistoryModelRig()
    let now = rig.pipeline.clock.now()
    let question = NtfyMessage(
      id: "asked", topic: "ask", time: now, title: "Deploy?", body: "Ship it?", priority: .max,
      tags: ["question"],
      actions: [
        MessageAction(kind: .answer, label: "Yes"), MessageAction(kind: .answer, label: "No"),
      ],
      expires: now.addingTimeInterval(600))
    try await rig.pipeline.history.append(question)
    let urgent = await rig.add("urgent", topic: "ask", priority: .max)
    await rig.start()
    let config = Config()
    func offersAcknowledge(_ message: NtfyMessage) -> Bool {
      DeliveryPolicy.content(for: message, config: config).buttons
        .contains { $0.action == .acknowledge }
    }
    let pending = Dictionary(
      uniqueKeysWithValues: rig.model.rows.map { ($0.key.id, rig.model.canAcknowledge($0)) })
    #expect(pending["asked"] == false)
    #expect(pending["asked"] == offersAcknowledge(question))
    #expect(pending["urgent"] == true)
    #expect(pending["urgent"] == offersAcknowledge(urgent))
    rig.model.stop()
  }
}
