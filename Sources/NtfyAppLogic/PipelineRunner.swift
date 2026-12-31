import NtfyCore

/// Everything that runs for one resolved configuration, as `PipelineRunner` keeps it.
public protocol RunningPipeline: Sendable {
  var handles: PipelineHandles { get }
  func shutdown() async
}

/// Builds a pipeline. The app root wires the real adapters behind it.
public protocol PipelineFactory: Sendable {
  /// Opens the history and starts everything; `settings` nil starts the local pipeline. Throws only
  /// when the history cannot be opened.
  func start(settings: Settings?) async throws(NtfyError) -> any RunningPipeline
}

/// Owns the running pipeline: builds it, tears it down when the connection settings change, and
/// tells the UI each time (`PipelineSource`). `PipelineReload` decides what a new configuration means.
///
/// A history that cannot be opened is its own outcome (`historyFailure`), not a pipeline that is
/// still starting: it is tried again with the delays of `ReloadRetry`, then every
/// `historyRetryInterval`. There is no fallback to the local pipeline, which needs the same history.
///
/// `apply` must not run twice at once; the caller has one task that consumes the reload requests.
public actor PipelineRunner: PipelineSource {
  public static let historyRetryInterval: Duration = .seconds(5 * 60)

  private let factory: any PipelineFactory
  private let retry: ReloadRetry
  private let log: @Sendable (String) -> Void
  private let logFailure: @Sendable (String) -> Void
  private let rebuildSignal = ChangeSignal()
  private var pipeline: (any RunningPipeline)?
  private var settings: Settings?
  private var failure: NtfyError?
  private var serverWithoutToken: String?
  private var stopped = false

  /// - Parameters:
  ///   - retry: asks for the next `apply` while one is needed.
  ///   - log: lines that can name the server.
  public init(
    factory: any PipelineFactory, retry: ReloadRetry,
    log: @escaping @Sendable (String) -> Void = { _ in },
    logFailure: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.factory = factory
    self.retry = retry
    self.log = log
    self.logFailure = logFailure
  }

  // MARK: PipelineSource

  public func current() async -> PipelineHandles? { pipeline?.handles }

  public func historyFailure() async -> NtfyError? { failure }

  public func tokenNeeded() async -> String? { serverWithoutToken }

  public nonisolated func rebuilds() -> AsyncStream<Void> { rebuildSignal.stream() }

  // MARK: Driving

  /// Brings what runs in line with the configuration as it was read now, and arms or ends the retry.
  public func apply(_ outcome: SettingsOutcome) async {
    guard !stopped else { return }
    if case .failed(let reason) = outcome {
      logFailure("configuration not read, keeping what runs: \(reason)")
    }
    var wanted: Settings?
    if case .resolved(let resolved) = outcome { wanted = resolved }
    let changed = noteTokenNeeded(outcome)
    switch PipelineReload.decide(current: settings, outcome: outcome) {
    case .keep:
      if let wanted { settings = wanted }
    case .idle:
      await teardown()
      log("nothing to connect with; local pipeline only")
    case .rebuild:
      await teardown()
    }
    // Without settings (nothing configured, or not read yet) this is the local pipeline: it keeps
    // `notify` working.
    if pipeline == nil {
      await build(wanted)
    } else if changed {
      // The same pipeline stays, but what the UI says about it does not.
      rebuildSignal.fire()
    }
    await updateRetry(after: outcome)
  }

  /// Ends the retry and tears the pipeline down. Nothing is built after it, and a pipeline that was
  /// being built is shut down again. Idempotent.
  public func stop() async {
    stopped = true
    await retry.stop()
    await teardown()
  }

  /// True when whether a server lacks its token changed. A failed resolution says nothing new
  /// about it.
  private func noteTokenNeeded(_ outcome: SettingsOutcome) -> Bool {
    let before = serverWithoutToken
    switch outcome {
    case .resolved, .unconfigured: serverWithoutToken = nil
    case .tokenNeeded(let server): serverWithoutToken = server
    case .failed: break
    }
    return serverWithoutToken != before
  }

  private func updateRetry(after outcome: SettingsOutcome) async {
    if failure != nil {
      await retry.failed(thenEvery: Self.historyRetryInterval)
    } else if case .failed = outcome, settings == nil {
      // A locked Keychain at launch changes no file: only asking again heals it.
      await retry.failed()
    } else {
      await retry.succeeded()
    }
  }

  private func build(_ wanted: Settings?) async {
    guard !stopped else { return }
    do throws(NtfyError) {
      let started = try await factory.start(settings: wanted)
      guard !stopped else {
        await started.shutdown()
        return
      }
      pipeline = started
      settings = wanted
      failure = nil
      rebuildSignal.fire()
      log("pipeline started for \(wanted?.origin ?? ServerOrigin.local)")
    } catch {
      logFailure("pipeline not started: \(error)")
      guard !stopped, failure != error else { return }
      failure = error
      rebuildSignal.fire()
    }
  }

  private func teardown() async {
    guard let running = pipeline else { return }
    pipeline = nil
    settings = nil
    rebuildSignal.fire()
    await running.shutdown()
  }
}
