import ArgumentParser
import NtfyCore

/// The single-value config keys `config get|set|reset` handle.
enum ConfigKey: String, CaseIterable, ExpressibleByArgument {
  case allowInsecure
  case allowPrivateNetworkActions
  case reAlert
  case reAlertIntervalSeconds
  case reAlertMinPriority
  case reAlertMaxRepeats
  case summaryEnabled = "summary.enabled"
  case summaryEngine = "summary.engine"
  case summaryProvider = "summary.provider"
  case summaryEndpoint = "summary.endpoint"
  case summaryModel = "summary.model"
  case summaryMinAwayMinutes = "summary.minAwayMinutes"

  /// What `set` accepts, for the usage message.
  var expectation: String {
    switch self {
    case .allowInsecure, .allowPrivateNetworkActions, .reAlert, .summaryEnabled:
      "true, false, on or off"
    case .summaryEngine: SummaryEngine.allCases.map(\.rawValue).joined(separator: ", ")
    case .summaryProvider: SummaryProvider.allCases.map(\.rawValue).joined(separator: ", ")
    case .summaryEndpoint: "an http(s) URL, or an empty value to clear it"
    case .summaryModel: "a model name"
    case .summaryMinAwayMinutes:
      "a whole number of minutes, \(numbers.lowerBound) to \(numbers.upperBound)"
    case .reAlertIntervalSeconds: "a whole number of seconds above 0"
    case .reAlertMinPriority: "a priority from 1 to 5"
    case .reAlertMaxRepeats: "a whole number, 0 or more"
    }
  }

  /// Validates `text` for this key; throws a usage error naming the key and what it takes.
  func parse(_ text: String) throws -> ScalarValue {
    let invalid = ValidationError("\(rawValue) must be \(expectation) (got \(text)).")
    switch self {
    case .allowInsecure, .allowPrivateNetworkActions, .reAlert, .summaryEnabled:
      return .bool(try Self.flag(text, otherwise: invalid))
    case .summaryEngine, .summaryProvider:
      guard isName(text) else { throw invalid }
      return .string(text)
    case .summaryEndpoint:
      let trimmed = text.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty { return .string("") }
      guard let endpoint = SummaryEndpoint.normalized(trimmed) else { throw invalid }
      return .string(endpoint)
    case .summaryModel:
      let model = text.trimmingCharacters(in: .whitespaces)
      guard !model.isEmpty else { throw invalid }
      return .string(model)
    default:
      guard let number = Int(text), numbers.contains(number) else { throw invalid }
      return .int(number)
    }
  }

  private func isName(_ text: String) -> Bool {
    guard self == .summaryEngine else { return SummaryProvider(rawValue: text) != nil }
    return SummaryEngine(rawValue: text) != nil
  }

  private static func flag(_ text: String, otherwise invalid: ValidationError) throws -> Bool {
    switch text.lowercased() {
    case "true", "on": return true
    case "false", "off": return false
    default: throw invalid
    }
  }

  /// The whole numbers a numeric key takes.
  private var numbers: ClosedRange<Int> {
    switch self {
    case .reAlertIntervalSeconds: 1...Int.max
    case .reAlertMinPriority: Priority.range
    case .summaryMinAwayMinutes: SummarySettings.minAwayMinutesRange
    default: 0...Int.max
    }
  }

  func value(in config: Config) -> ScalarValue {
    switch self {
    case .allowInsecure: .bool(config.allowInsecure)
    case .allowPrivateNetworkActions: .bool(config.allowPrivateNetworkActions)
    case .reAlert: .bool(config.reAlert)
    case .reAlertIntervalSeconds: .int(config.reAlertIntervalSeconds)
    case .reAlertMinPriority: .int(config.reAlertMinPriority)
    case .reAlertMaxRepeats: .int(config.reAlertMaxRepeats)
    case .summaryEnabled, .summaryEngine, .summaryProvider, .summaryEndpoint, .summaryModel,
      .summaryMinAwayMinutes:
      summaryValue(config.summary)
    }
  }

  private func summaryValue(_ summary: SummarySettings) -> ScalarValue {
    switch self {
    case .summaryEnabled: .bool(summary.enabled)
    case .summaryEngine: .string(summary.engine.rawValue)
    case .summaryProvider: .string(summary.provider.rawValue)
    case .summaryEndpoint: .string(summary.endpoint ?? "")
    case .summaryModel: .string(summary.model)
    default: .int(summary.minAwayMinutes)
    }
  }

  /// The default, which for the model depends on the provider of `config`.
  func defaultValue(in config: Config) -> ScalarValue {
    guard self == .summaryModel else { return value(in: Config()) }
    return .string(config.summary.provider.presetModel)
  }

  func reset(_ config: inout Config) {
    guard self != .summaryProvider else { return config.summary.resetProvider() }
    apply(defaultValue(in: config), to: &config)
  }

  func apply(_ value: ScalarValue, to config: inout Config) {
    switch (self, value) {
    case (.allowInsecure, .bool(let flag)): config.allowInsecure = flag
    case (.allowPrivateNetworkActions, .bool(let flag)): config.allowPrivateNetworkActions = flag
    case (.reAlert, .bool(let flag)): config.reAlert = flag
    case (.reAlertIntervalSeconds, .int(let number)): config.reAlertIntervalSeconds = number
    case (.reAlertMinPriority, .int(let number)):
      config.reAlertMinPriority = Priority(clamping: number).rawValue
    case (.reAlertMaxRepeats, .int(let number)): config.reAlertMaxRepeats = number
    default: applySummary(value, to: &config.summary)
    }
  }

  private func applySummary(_ value: ScalarValue, to summary: inout SummarySettings) {
    switch (self, value) {
    case (.summaryEnabled, .bool(let flag)): summary.enabled = flag
    case (.summaryEngine, .string(let text)):
      if let engine = SummaryEngine(rawValue: text) { summary.engine = engine }
    case (.summaryProvider, .string(let text)):
      if let provider = SummaryProvider(rawValue: text) { summary.select(provider) }
    case (.summaryEndpoint, .string(let text)): summary.endpoint = text.isEmpty ? nil : text
    case (.summaryModel, .string(let text)): summary.model = text
    case (.summaryMinAwayMinutes, .int(let number)): summary.minAwayMinutes = number
    default: break
    }
  }
}

enum ScalarValue: Encodable, Sendable, Hashable, CustomStringConvertible {
  case bool(Bool)
  case int(Int)
  case string(String)

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .bool(let flag): try container.encode(flag)
    case .int(let number): try container.encode(number)
    case .string(let text): try container.encode(text)
    }
  }

  var description: String {
    switch self {
    case .bool(let flag): flag ? "true" : "false"
    case .int(let number): String(number)
    case .string(let text): text
    }
  }
}

/// What `config get|set|reset` print.
struct ScalarSetting: Encodable, Sendable {
  let key: String
  let value: ScalarValue
  /// Whether the value is the default.
  let isDefault: Bool

  init(_ key: ConfigKey, in config: Config) {
    self.key = key.rawValue
    value = key.value(in: config)
    isDefault = value == key.defaultValue(in: config)
  }

  var text: String { "\(key) = \(value)" + (isDefault ? " (default)" : "") }
}

struct ConfigGet: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "get", abstract: "Print the value of a setting.",
    discussion: "Example: ntfy-mac config get reAlertIntervalSeconds")

  @Argument(help: "The setting.") var key: ConfigKey
  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let config = try await environment.config.loadChecked()
    let setting = ScalarSetting(key, in: config)
    out.result(setting, text: setting.text)
  }
}

struct ConfigSet: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "set", abstract: "Change a setting.",
    discussion: """
      Booleans take true, false, on or off. reAlertIntervalSeconds is above 0,
      reAlertMinPriority 1 to 5, reAlertMaxRepeats 0 or more, summary.minAwayMinutes 0 to 10080 (a
      week). summary.provider also sets summary.endpoint and summary.model to that provider's preset
      (custom keeps the endpoint and clears the model). The running app picks the change up through
      its config watcher.

        ntfy-mac config set reAlert off
        ntfy-mac config set reAlertIntervalSeconds 600
      """)

  @Argument(help: "The setting.") var key: ConfigKey
  @Argument(help: "The new value.") var value: String
  @OptionGroup var output: OutputOptions

  func validate() throws {
    _ = try key.parse(value)
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let parsed = try key.parse(value)
    if key == .summaryEndpoint, case .string(let endpoint) = parsed, !endpoint.isEmpty {
      let allowInsecure = try await environment.config.loadChecked().allowInsecure
      guard SummaryEndpoint.isSecure(endpoint, allowInsecure: allowInsecure) else {
        throw CLIFailure.runtime(
          "insecure-server",
          "Refusing a plain http endpoint: messages and key would travel unprotected. Use https, "
            + "or turn on: ntfy-mac config set allowInsecure true")
      }
    }
    let key = key
    if key == .summaryEndpoint, case .string(let endpoint) = parsed {
      try await environment.keepSummaryKey(movingTo: endpoint.isEmpty ? nil : endpoint, out)
    }
    if key == .summaryProvider, case .string(let name) = parsed,
      let provider = SummaryProvider(rawValue: name)
    {
      try await environment.keepSummaryKey(selecting: provider, out)
    }
    try await environment.config.update { key.apply(parsed, to: &$0) }
    let config = try await environment.config.load()
    let setting = ScalarSetting(key, in: config)
    out.result(setting, text: setting.text)
  }
}

struct ConfigReset: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "reset", abstract: "Restore a setting to its default.",
    discussion: "Example: ntfy-mac config reset reAlertIntervalSeconds")

  @Argument(help: "The setting.") var key: ConfigKey
  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let key = key
    if key == .summaryEndpoint { try await environment.keepSummaryKey(movingTo: nil, out) }
    if key == .summaryProvider { try await environment.keepSummaryKey(selecting: nil, out) }
    try await environment.config.update { key.reset(&$0) }
    let setting = ScalarSetting(key, in: try await environment.config.load())
    out.result(setting, text: setting.text)
  }
}
