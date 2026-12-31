import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Synchronization

/// A pipeline source the test swaps by hand.
final class ManualPipelineSource: PipelineSource {
  private let handles = Mutex<PipelineHandles?>(nil)
  private let failure = Mutex<NtfyError?>(nil)
  private let signal = ChangeSignal()

  func set(_ new: PipelineHandles?) {
    handles.withLock { $0 = new }
    failure.withLock { $0 = nil }
    signal.fire()
  }

  /// The history cannot be opened: no pipeline runs.
  func fail(_ error: NtfyError) {
    handles.withLock { $0 = nil }
    failure.withLock { $0 = error }
    signal.fire()
  }

  func current() async -> PipelineHandles? { handles.withLock { $0 } }
  func historyFailure() async -> NtfyError? { failure.withLock { $0 } }
  func rebuilds() -> AsyncStream<Void> { signal.stream() }
}

/// One pipeline over the in-memory fakes. With `connected` it has a supervisor on a manual
/// stream, like a configured server.
struct PipelineFixture {
  let clock = FakeClock()
  let poster = RecordingNotificationPoster()
  let history: InMemoryHistoryStore
  let config: InMemoryConfigStore
  let delivery: DeliveryService
  let stream = ManualMessageStream()
  let supervisor: StreamSupervisor?
  let attachments = StubAttachmentFetcher()
  let handles: PipelineHandles

  init(
    withServer: Bool = false, config initial: Config = Config(),
    meeting: (any MeetingStateProviding)? = nil
  ) {
    history = InMemoryHistoryStore(clock: clock)
    config = InMemoryConfigStore(initial)
    delivery = DeliveryService(
      poster: poster, history: history, inbox: history, config: config, clock: clock,
      meeting: meeting)
    if withServer {
      supervisor = StreamSupervisor(
        ports: StreamSupervisor.Ports(
          stream: stream, poller: ScriptedMessagePoller(),
          topics: ScriptedTopicSource(topics: ["alerts"]),
          cursor: InMemoryCursorStore(), history: history, delivery: RecordingDelivery(),
          systemEvents: ManualSystemEvents(), clock: clock),
        options: StreamSupervisor.Options())
    } else {
      supervisor = nil
    }
    handles = PipelineHandles(
      store: history, delivery: delivery, supervisor: supervisor, attachments: attachments)
  }

  func message(
    _ id: String, topic: String = "alerts", age: TimeInterval = 0, title: String? = nil,
    priority: Priority = .default
  ) -> NtfyMessage {
    NtfyMessage(
      id: id, topic: topic, time: clock.now().addingTimeInterval(-age), title: title,
      body: "body \(id)", priority: priority)
  }

  func seed(_ ids: [String], priority: Priority = .default) async {
    for (index, id) in ids.enumerated() {
      _ = try? await history.append(
        message(id, age: Double(ids.count - index), priority: priority))
    }
  }
}

/// The health record as the model sees it, set by hand.
actor ManualLooks: LookRecording {
  private var last: Date?
  private let gap: HealthGap?
  private let clock: FakeClock

  init(last: Date? = nil, gap: HealthGap? = nil, clock: FakeClock) {
    self.last = last
    self.gap = gap
    self.clock = clock
  }

  func lastLook() -> Date? { last }
  func look(panel: Bool) { last = clock.now() }
  func lastGap() -> HealthGap? { gap }
}

/// The model over a manual source and an in-memory config, with a bounded wait.
@MainActor
struct ModelRig {
  let source = ManualPipelineSource()
  let permission = InMemoryNotificationPermission(.allowed)
  let configChanges = ChangeSignal()
  let meeting = ManualMeetingState()
  let pipeline: PipelineFixture
  let model: AppModel

  init(
    pipeline: PipelineFixture = PipelineFixture(), recentLimit: Int = 8,
    calendar: Calendar = Calendar(identifier: .gregorian), looks: ManualLooks? = nil
  ) {
    self.pipeline = pipeline
    source.set(pipeline.handles)
    let signal = configChanges
    model = AppModel(
      source: source, meeting: meeting, config: pipeline.config, permissions: permission,
      clock: pipeline.clock,
      configChanges: { signal.stream() }, looks: looks, calendar: calendar, recentLimit: recentLimit
    )
  }

  /// Polls `condition` between yields, up to a wall-clock deadline.
  func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    await NtfyTesting.eventually { condition() }
  }
}
