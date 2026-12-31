import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyIPC
import NtfyTesting
import Testing

@Suite struct IPCRequestHandlerTests {
  @Test func notifyPostsWithoutAnyConfiguration() async throws {
    let rig = HandlerRig()
    let response = await rig.notify(NotifyPayload(title: "Hi", body: "Deploy done", priority: 4))

    #expect(response.status == .success)
    #expect(response.result?.notify?.posted == true)
    #expect(await rig.waitForPosts(1))
    let posted = try #require(await rig.poster.posted.first)
    #expect(posted.messageRef.topic == IPCRequestHandler.localTopic)
    #expect(try await rig.history.newestMessages(5).count == 1)
  }

  @Test func deniedPermissionIsPermissionDenied() async {
    let rig = HandlerRig(permission: NotificationPermission(authorization: .denied))
    let response = await rig.notify(NotifyPayload(body: "x"))

    #expect(response.code == .permissionDenied)
    #expect(await rig.poster.attempts == 0)
  }

  @Test func pausedNotifyIsStoredButNotPosted() async throws {
    var config = Config()
    config.pausedUntil = FakeClock().now().addingTimeInterval(3600)
    let rig = HandlerRig(config: config)
    let response = await rig.notify(NotifyPayload(body: "x"))

    #expect(response.status == .success)
    #expect(response.result?.notify?.posted == false)
    #expect(try await rig.history.newestMessages(5).count == 1)
    #expect(await rig.poster.attempts == 0)
  }

  @Test func missingOrEmptyBodyIsBadRequest() async {
    let rig = HandlerRig()
    #expect(await rig.send(Request(id: "1", command: .notify)).code == .badRequest)
    #expect(await rig.notify(NotifyPayload(body: "")).code == .badRequest)
    #expect(await rig.poster.attempts == 0)
  }

  @Test func statusNamesTheFollowedTopicsOnceThereIsAPipeline() async {
    let request = Request(id: "1", command: .status)
    #expect(await HandlerRig().send(request).result?.status?.topics == ["local"])
    let down = HandlerRig(pipelineAvailable: false)
    #expect(await down.send(request).result?.status?.topics == nil)
  }

  @Test func aSecondNotifyWithTheSameIdReplacesTheFirst() async throws {
    let rig = HandlerRig()
    let first = await rig.notify(NotifyPayload(body: "50%", sequenceID: "build"))
    #expect(first.result?.notify?.id == "build")
    #expect(await rig.waitForPosts(1))
    _ = await rig.notify(NotifyPayload(body: "done", sequenceID: "build"))
    rig.clock.advance(by: .seconds(5))
    #expect(await rig.waitForPosts(2))
    #expect(await rig.poster.posted.map(\.identifier) == ["local/build", "local/build"])
    #expect(try await rig.history.newestMessages(5).map(\.body) == ["done"])
  }

  @Test func notifyWithoutAnIdAnswersTheMessagesId() async throws {
    let rig = HandlerRig()
    let id = try #require(await rig.notify(NotifyPayload(body: "x")).result?.notify?.id)
    #expect(try await rig.history.newestMessages(5).map(\.id) == [id])
    #expect(id.wholeMatch(of: /[-_A-Za-z0-9]{1,64}/) != nil)
  }

  @Test func clearTakesTheNotificationAwayAndAcknowledgesIt() async throws {
    let rig = HandlerRig()
    _ = await rig.notify(NotifyPayload(body: "x", priority: 5, sequenceID: "build"))
    #expect(await rig.waitForPosts(1))
    let clear = Request(
      id: "1", command: .clear, clear: MessageTarget(topic: "local", id: "build"))
    #expect(await rig.send(clear).status == .success)
    #expect(await rig.poster.removed == ["local/build"])
    let id = try #require(try await rig.history.newestMessages(5).first?.id)
    let stored = try await rig.history.message(topic: "local", id: id)
    #expect(stored?.ackedAt != nil)
    #expect(await rig.send(clear).status == .success)
  }

  @Test func clearOfAnUnknownKeySucceedsAndBadOnesAreRefused() async {
    let rig = HandlerRig()
    func clear(_ topic: String, _ key: String) async -> Response {
      await rig.send(
        Request(id: "1", command: .clear, clear: MessageTarget(topic: topic, id: key)))
    }
    #expect(await clear("local", "nobody").status == .success)
    #expect(await clear("local", "a/b").code == .badRequest)
    #expect(await clear("alerts", "build").code == .badRequest)
    #expect(await rig.notify(NotifyPayload(body: "x", sequenceID: "a/b")).code == .badRequest)
  }

  @Test func ackOfUnknownMessageIsNotFound() async {
    let rig = HandlerRig()
    let response = await rig.send(
      Request(id: "1", command: .ack, ack: MessageTarget(topic: "local", id: "nope")))
    #expect(response.code == .notFound)
  }

  @Test func ackRemindAndAckAllWorkOnLocalMessages() async throws {
    let rig = HandlerRig()
    _ = await rig.notify(NotifyPayload(body: "one", priority: 5))
    _ = await rig.notify(NotifyPayload(body: "two", priority: 5))
    let stored = try await rig.history.newestMessages(5)
    #expect(stored.count == 2)
    let first = stored[0]

    let remind = await rig.send(
      Request(
        id: "2", command: .remind,
        remind: RemindPayload(topic: first.topic, id: first.id, until: Date.distantFuture)))
    #expect(remind.status == .success)

    let ack = await rig.send(
      Request(id: "3", command: .ack, ack: MessageTarget(topic: first.topic, id: first.id)))
    #expect(ack.status == .success)

    let all = await rig.send(Request(id: "4", command: .ackAll, ackAll: AckAllPayload(topic: nil)))
    #expect(all.result?.ackAll?.acknowledged == 1)
  }

  @Test func deleteRemovesOneMessageAndItsNotification() async throws {
    let rig = HandlerRig()
    _ = await rig.notify(NotifyPayload(body: "one"))
    _ = await rig.notify(NotifyPayload(body: "two"))
    #expect(await rig.waitForPosts(1))
    let stored = try await rig.history.newestMessages(5)
    let first = stored[0]
    let response = await rig.send(
      Request(id: "1", command: .delete, delete: DeletePayload(topic: first.topic, id: first.id)))
    #expect(response.status == .success)
    #expect(response.result?.delete?.deleted == 1)
    #expect(await rig.poster.removed == ["local/\(first.id)"])
    #expect(try await rig.history.newestMessages(5).map(\.id) == [stored[1].id])
    let again = await rig.send(
      Request(id: "2", command: .delete, delete: DeletePayload(topic: first.topic, id: first.id)))
    #expect(again.code == .notFound)
  }

  @Test func deleteWithoutAnIdClearsTheTopic() async throws {
    let rig = HandlerRig()
    _ = await rig.notify(NotifyPayload(body: "one"))
    _ = await rig.notify(NotifyPayload(body: "two"))
    let response = await rig.send(
      Request(id: "1", command: .delete, delete: DeletePayload(topic: IPCRequestHandler.localTopic))
    )
    #expect(response.result?.delete?.deleted == 2)
    #expect(try await rig.history.newestMessages(5).isEmpty)
    let empty = await rig.send(
      Request(id: "2", command: .delete, delete: DeletePayload(topic: "nothing")))
    #expect(empty.status == .success)
    #expect(empty.result?.delete?.deleted == 0)
  }

  @Test func aFailedDeleteIsAnInternalErrorNotAMissingMessageOrACount() async {
    let rig = HandlerRig()
    await rig.history.setReadFailure(.storage("locked"))
    for id in ["x", nil] {
      let response = await rig.send(
        Request(id: "1", command: .delete, delete: DeletePayload(topic: "local", id: id)))
      #expect(response.code == .internalError)
    }
  }

  @Test func deleteNeedsATargetAndAPipeline() async {
    #expect(await HandlerRig().send(Request(id: "1", command: .delete)).code == .badRequest)
    let rig = HandlerRig(pipelineAvailable: false)
    let response = await rig.send(
      Request(id: "1", command: .delete, delete: DeletePayload(topic: "local", id: "x")))
    #expect(response.code == .appUnavailable)
  }

  @Test func noPipelineIsAppUnavailable() async {
    let rig = HandlerRig(pipelineAvailable: false)
    #expect(await rig.notify(NotifyPayload(body: "x")).code == .appUnavailable)
    let ack = await rig.send(
      Request(id: "1", command: .ack, ack: MessageTarget(topic: "local", id: "x")))
    #expect(ack.code == .appUnavailable)
  }

  @Test func reconnectNeedsAStream() async {
    let request = Request(id: "1", command: .reconnect)
    let none = await HandlerRig().send(request)
    #expect(none.code == .appUnavailable)
    #expect(none.permanent == true)
    let restarting = await HandlerRig(pipelineAvailable: false).send(request)
    #expect(restarting.code == .appUnavailable)
    #expect(restarting.permanent == nil)
  }

  @Test func statusWorksWithoutAStream() async throws {
    let rig = HandlerRig()
    let response = await rig.send(Request(id: "1", command: .status))
    #expect(response.result?.status?.connection == "stopped")
  }
}

@Suite struct NotifyValidationTests {
  private func code(_ payload: NotifyPayload) async -> ErrorCode? {
    await HandlerRig().notify(payload).code
  }

  @Test func clickURLMustPassTheURLPolicy() async {
    let bad = URL(string: "file:///etc/passwd")
    #expect(await code(NotifyPayload(body: "x", clickURL: bad)) == .badRequest)
    let javascript = URL(string: "javascript:alert(1)")
    #expect(await code(NotifyPayload(body: "x", clickURL: javascript)) == .badRequest)
    let fine = URL(string: "https://example.com/a")
    #expect(await code(NotifyPayload(body: "x", clickURL: fine)) == nil)
  }

  @Test func lengthsAreCapped() async {
    #expect(
      await code(NotifyPayload(title: String(repeating: "a", count: 257), body: "x")) == .badRequest
    )
    #expect(await code(NotifyPayload(title: String(repeating: "a", count: 256), body: "x")) == nil)
    #expect(await code(NotifyPayload(body: String(repeating: "a", count: 4097))) == .badRequest)
    #expect(await code(NotifyPayload(body: String(repeating: "a", count: 4096))) == nil)
    let manyTags = Array(repeating: "t", count: 17)
    #expect(await code(NotifyPayload(body: "x", tags: manyTags)) == .badRequest)
    let longTag = [String(repeating: "t", count: 65)]
    #expect(await code(NotifyPayload(body: "x", tags: longTag)) == .badRequest)
    #expect(await code(NotifyPayload(body: "x", tags: Array(repeating: "t", count: 16))) == nil)
  }

  @Test func dismissIsClampedAndMustBeFinite() async {
    #expect(await code(NotifyPayload(body: "x", dismissAfterSeconds: .nan)) == .badRequest)
    #expect(await code(NotifyPayload(body: "x", dismissAfterSeconds: .infinity)) == .badRequest)
    #expect(await code(NotifyPayload(body: "x", dismissAfterSeconds: -5)) == nil)
    #expect(await code(NotifyPayload(body: "x", dismissAfterSeconds: 1e9)) == nil)
  }
}
