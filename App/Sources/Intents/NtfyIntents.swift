import AppIntents
import NtfyAppLogic
import NtfyCore

// The actions Shortcuts, Spotlight and a launcher offer. They only translate: what happens is
// `IntentActing`, registered by the app at launch. None of them opens a window.

/// How long the pause lasts.
enum PauseLength: String, AppEnum {
  case halfHour
  case hour
  case morning
  case untilResumed

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pause Length"
  static let caseDisplayRepresentations: [PauseLength: DisplayRepresentation] = [
    .halfHour: "30 minutes",
    .hour: "1 hour",
    .morning: "Until 08:00",
    .untilResumed: "Until resumed",
  ]

  var choice: PauseChoice {
    switch self {
    case .halfHour: .duration(30 * 60)
    case .hour: .duration(60 * 60)
    case .morning: .untilMorning
    case .untilResumed: .indefinitely
    }
  }
}

/// ntfy's five priorities.
enum MessagePriority: Int, AppEnum {
  case min = 1
  case low
  case normal
  case high
  case urgent

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Priority"
  static let caseDisplayRepresentations: [MessagePriority: DisplayRepresentation] = [
    .min: "Minimum",
    .low: "Low",
    .normal: "Default",
    .high: "High",
    .urgent: "Urgent",
  ]

  var priority: Priority { Priority(rawValue: rawValue) ?? .default }
}

struct PauseAlertsIntent: AppIntent {
  static let title: LocalizedStringResource = "Pause Alerts"
  static let description = IntentDescription("Holds notifications back. Messages still arrive.")

  @Parameter(title: "Length", default: .hour) var length: PauseLength
  @Dependency private var actions: any IntentActing

  static var parameterSummary: some ParameterSummary {
    Summary("Pause alerts for \(\.$length)")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let sentence = try await actions.pause(length.choice)
    return .result(dialog: "\(sentence)")
  }
}

struct ResumeAlertsIntent: AppIntent {
  static let title: LocalizedStringResource = "Resume Alerts"
  static let description = IntentDescription("Ends a pause.")

  @Dependency private var actions: any IntentActing

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let sentence = try await actions.resume()
    return .result(dialog: "\(sentence)")
  }
}

struct ClearAlertsIntent: AppIntent {
  static let title: LocalizedStringResource = "Clear Alerts"
  static let description = IntentDescription("Marks alerts read and stops their repeats.")

  @Parameter(title: "Topic") var topic: String?
  @Dependency private var actions: any IntentActing

  static var parameterSummary: some ParameterSummary {
    Summary("Clear alerts") {
      \.$topic
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let sentence = try await actions.clear(topic: topic)
    return .result(dialog: "\(sentence)")
  }
}

struct SendMessageIntent: AppIntent {
  static let title: LocalizedStringResource = "Send Message"
  static let description = IntentDescription("Publishes a message to a topic on your server.")

  @Parameter(title: "Topic") var topic: String
  @Parameter(title: "Text") var text: String
  @Parameter(title: "Priority", default: .normal) var priority: MessagePriority
  @Dependency private var actions: any IntentActing

  static var parameterSummary: some ParameterSummary {
    Summary("Send \(\.$text) to \(\.$topic)") {
      \.$priority
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let sentence = try await actions.send(topic: topic, text: text, priority: priority.priority)
    return .result(dialog: "\(sentence)")
  }
}
