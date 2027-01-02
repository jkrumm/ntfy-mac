import Foundation
import NtfyCore

/// What Shortcuts, Spotlight and a launcher can ask the app to do. Each action answers with a
/// sentence for the user or throws an `IntentError`.
public protocol IntentActing: Sendable {
  func pause(_ choice: PauseChoice) async throws -> String
  func resume() async throws -> String
  /// What the panel's Done All does, for every topic or for `topic` alone.
  func clear(topic: String?) async throws -> String
  func send(topic: String, text: String, priority: Priority) async throws -> String
}

/// Why an action did not happen, in words the system can show.
public struct IntentError: Error, Hashable, CustomLocalizedStringResourceConvertible {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }

  public var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// The actions over the running app: the model the panel uses and the composer's publisher.
@MainActor
public final class IntentActions: IntentActing {
  /// The system may start the app for an action, so the pipeline gets this long to come up.
  private static let readySteps = 30
  private static let readyStep: Duration = .milliseconds(100)

  private let model: AppModel
  private let publisher: any PublisherProviding
  private let clock: any NtfyCore.Clock
  private let calendar: Calendar

  public init(
    model: AppModel, publisher: any PublisherProviding, clock: any NtfyCore.Clock,
    calendar: Calendar = .autoupdatingCurrent
  ) {
    self.model = model
    self.publisher = publisher
    self.clock = clock
    self.calendar = calendar
  }

  /// Only writes the config, so it needs no running pipeline.
  public func pause(_ choice: PauseChoice) async throws -> String {
    let until = choice.end(from: clock.now(), calendar: calendar)
    do throws(NtfyError) {
      try await model.savePause(until: until)
    } catch {
      throw IntentError(ActionFailure.text("Not paused", error))
    }
    if PauseWindow.isIndefinite(until) { return "Alerts are paused until you resume." }
    let time = Date.FormatStyle(
      locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone
    ).hour().minute()
    return "Alerts are paused until \(until.formatted(time))."
  }

  public func resume() async throws -> String {
    try await ready()
    do throws(NtfyError) {
      try await model.endPause()
    } catch {
      throw IntentError(ActionFailure.text("Not resumed", error))
    }
    return "The pause has ended."
  }

  public func clear(topic: String?) async throws -> String {
    try await ready()
    let name = topic.map(Self.trimmed).flatMap { $0.isEmpty ? nil : $0 }
    let count: Int
    do throws(NtfyError) {
      count = try await model.clearShown(topic: name)
    } catch {
      throw IntentError(ActionFailure.text("Not cleared", error))
    }
    return count == 1 ? "Cleared 1 message." : "Cleared \(count) messages."
  }

  public func send(topic: String, text: String, priority: Priority) async throws -> String {
    let topic = Self.trimmed(topic)
    let text = Self.trimmed(text)
    guard !topic.isEmpty else { throw IntentError("The topic is empty.") }
    guard !text.isEmpty else { throw IntentError("The message is empty.") }
    let refusal: String?
    do throws(NtfyError) {
      refusal = try await publisher.publish(text, to: topic, priority: priority)
    } catch {
      throw IntentError(Self.describe(error))
    }
    if let refusal { throw IntentError(refusal) }
    return "Sent to \(topic)."
  }

  private func ready() async throws {
    var waited = 0
    while model.handles == nil {
      guard waited < Self.readySteps else {
        throw IntentError("ntfy-mac is not ready yet. Try again in a moment.")
      }
      try await clock.sleep(for: Self.readyStep)
      waited += 1
    }
  }

  /// The composer's words, except where they point at its text box.
  private static func describe(_ error: NtfyError) -> String {
    error == .serverUnreachable
      ? "The server could not be reached. The message was not sent."
      : ComposerErrorText.describe(error)
  }

  private static func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
