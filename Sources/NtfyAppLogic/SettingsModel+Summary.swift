import Foundation
import NtfyCore

/// The Test button of the away digest.
public enum SummaryTestState: Sendable, Hashable {
  case idle
  case testing
  /// The endpoint answered; the model's reply, shortened.
  case succeeded(String)
  case failed(String)

  public var isTesting: Bool { self == .testing }
}

extension SettingsModel {
  // MARK: Away digest

  public func setSummaryEnabled(_ enabled: Bool) async {
    await write { $0.summary.enabled = enabled }
  }

  public func setSummaryEngine(_ engine: SummaryEngine) async {
    await write { $0.summary.engine = engine }
  }

  /// Picks a preset, which writes provider, endpoint and model in one go. A typed key belongs to
  /// the provider it was typed for, so it is dropped.
  public func setSummaryProvider(_ provider: SummaryProvider) async {
    guard provider != config.summary.provider else { return }
    do throws(NtfyError) {
      let old = try await store.load().summary
      var new = old
      new.select(provider)
      try await summaryKeys.keepSummaryKey(from: old, to: new)
    } catch {
      refuse("The provider was not changed, because the saved key could not be kept: \(error)")
      return
    }
    summaryKeyText = ""
    summaryTest = .idle
    await write { $0.summary.select(provider) }
    summaryEndpointText = config.summary.endpoint ?? ""
    summaryModelText = config.summary.model
  }

  /// What the chosen engine means here and now: who writes the line, and where the messages go.
  public var summaryEngineNote: String {
    let summary = config.summary
    let sent =
      summary.endpoint.flatMap(SummaryEndpoint.remoteHost).map {
        "Titles and the start of routine messages go to \($0)."
      } ?? "Written by the model server on this Mac."
    let free = "Free. Nothing leaves this Mac."
    let off = "Apple Intelligence is off on this Mac. You get the facts."
    let hasKey = hasSummaryKey && !isSummaryKeyElsewhere
    let hasEndpoint = summary.endpoint != nil && (hasKey || !summary.provider.needsKey)
    return switch config.summary.engine {
    case .auto where hasEndpoint: sent
    case .auto where isDeviceModelAvailable: "Written on this Mac. \(free)"
    case .auto: off
    case .device: isDeviceModelAvailable ? free : off
    case .endpoint where hasEndpoint: sent
    case .endpoint: "The endpoint or its key is missing. You get the facts."
    case .counts: "You get the facts."
    }
  }

  /// Saves the typed endpoint; an empty one clears it. Refused: something that is not an http(s)
  /// URL, and plain http without `allowInsecure`, as the CLI does. `false` when refused.
  @discardableResult
  public func commitSummaryEndpoint() async -> Bool {
    let typed = summaryEndpointText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !typed.isEmpty else {
      guard await keepSummaryKey(movingTo: nil) else { return false }
      await write { $0.summary.endpoint = nil }
      return true
    }
    guard let endpoint = SummaryEndpoint.normalized(typed) else {
      refuse("The endpoint must be an http(s) address such as https://api.anthropic.com.")
      return false
    }
    guard SummaryEndpoint.isSecure(endpoint, allowInsecure: config.allowInsecure) else {
      refuse("A plain http endpoint would send messages and key unprotected. Use https.")
      return false
    }
    guard await keepSummaryKey(movingTo: endpoint) else { return false }
    summaryEndpointText = endpoint
    await write { $0.summary.endpoint = endpoint }
    return true
  }

  private func keepSummaryKey(movingTo endpoint: String?) async -> Bool {
    do throws(NtfyError) {
      let saved = try await store.load().summary.endpoint
      try await summaryKeys.keepSummaryKey(at: saved, movingTo: endpoint)
      return true
    } catch {
      refuse("The endpoint was not changed, because the saved key could not be kept: \(error)")
      return false
    }
  }

  /// Saves the typed model; an empty one restores the provider's default.
  public func commitSummaryModel() async {
    let typed = summaryModelText.trimmingCharacters(in: .whitespacesAndNewlines)
    let model = typed.isEmpty ? config.summary.provider.presetModel : typed
    summaryModelText = model
    await write { $0.summary.model = model }
  }

  public func setSummaryMinAwayMinutes(_ minutes: Int) async {
    guard minutes >= 0 else {
      refuse("The minutes away must be 0 or more.")
      return
    }
    await write { $0.summary.minAwayMinutes = minutes }
  }

  /// Stores the typed key in the Keychain, for the endpoint as typed, else the saved one.
  public func saveSummaryKey() async {
    let key = summaryKeyText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty else { return }
    do throws(NtfyError) {
      let endpoint =
        SummaryEndpoint.normalized(summaryEndpointText) ?? config.summary.endpoint
      try await summaryKeys.setSummaryKey(key, for: endpoint)
      summaryKeyText = ""
      hasSummaryKey = true
      isSummaryKeyElsewhere = !SummaryKey(key: key, endpoint: endpoint)
        .belongs(to: config.summary.endpoint)
      notice = nil
    } catch {
      notice = "The key could not be saved: \(error)"
    }
  }

  public func clearSummaryKey() async {
    do throws(NtfyError) {
      try await summaryKeys.deleteToken()
      hasSummaryKey = false
      isSummaryKeyElsewhere = false
      notice = nil
    } catch {
      notice = "The key could not be removed: \(error)"
    }
  }

  /// One tiny request with the typed endpoint and model and the stored key; the answer, or why
  /// there was none, goes to `summaryTest`.
  public func testSummary() async {
    guard !summaryTest.isTesting else { return }
    summaryTest = .testing
    // A refused endpoint must not leave the saved one to answer for it.
    guard await commitSummaryEndpoint() else {
      summaryTest = .failed(notice ?? "The endpoint was refused.")
      return
    }
    await commitSummaryModel()
    guard config.summary.endpoint != nil else {
      summaryTest = .failed("Enter an endpoint first.")
      return
    }
    if !summaryKeyText.isEmpty { await saveSummaryKey() }
    guard
      let summarizer = await summarizers.summarizer(
        for: config.summary, allowInsecure: config.allowInsecure)
    else {
      summaryTest = .failed(
        isSummaryKeyElsewhere
          ? "The saved key is for another endpoint. Enter the key for this one."
          : "Store the key first.")
      return
    }
    do throws(NtfyError) {
      let reply = try await summarizer.line(SummaryPrompt.sample(now: app.clock.now()))
      summaryTest = .succeeded(String(reply.prefix(120)))
    } catch {
      summaryTest = .failed(Self.explanation(of: error))
    }
  }

  static func explanation(of error: NtfyError) -> String {
    switch error {
    case .unauthorized: "The endpoint rejected the key."
    case .serverUnreachable: "The endpoint did not answer in time, or answered with a server error."
    case .rateLimited: "The endpoint is limiting requests; try again in a minute."
    case .redirected: "The endpoint redirected; the key is never sent to another address."
    case .insecureServer: "A plain http endpoint would send messages and key unprotected."
    case .invalidResponse(let detail): "Unexpected answer: \(detail)"
    case .invalidTopic, .noTopics, .appUnavailable, .appTimedOut, .permissionDenied, .storage:
      "The test failed: \(error)."
    }
  }
}
