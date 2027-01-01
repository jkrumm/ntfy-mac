import Foundation

/// Who writes the digest's extra line about the routine messages.
public enum SummaryEngine: String, Sendable, Hashable, CaseIterable {
  /// The endpoint when its address and key are there, else this Mac, else nobody.
  case auto
  /// The model of this Mac, never the endpoint.
  case device
  case endpoint
  /// Nobody: the facts alone.
  case counts
}

/// The `summary` group of the config file: the optional "while you were away" digest.
///
/// Off by default. The API key is not here; it lives in the Keychain (`SummaryKey`).
public struct SummarySettings: Sendable, Hashable {
  public static let defaultModel = "claude-haiku-5-5"
  public static let defaultMinAwayMinutes = 60
  public static let defaultMinMessages = 3
  /// A week. Seconds are counted from it, so a huge value would overflow.
  public static let minAwayMinutesRange = 0...10_080

  public var enabled: Bool
  public var engine: SummaryEngine
  public var provider: SummaryProvider
  /// Base URL of the API, such as `https://api.anthropic.com` or a gateway prefix.
  /// `/v1/messages` is appended for `anthropic`, `/chat/completions` for every other provider.
  public var endpoint: String?
  /// Empty: the first model the server lists (`SummaryProvider.presetModel`).
  public var model: String
  /// Away for at least this long, then the digest.
  public var minAwayMinutes: Int {
    didSet { minAwayMinutes = Self.capped(minAway: minAwayMinutes) }
  }
  /// Ignored since a digest is posted only for something open; kept so a written value survives.
  public var minMessages: Int

  public init(
    enabled: Bool = false, engine: SummaryEngine = .auto,
    provider: SummaryProvider = .anthropic, endpoint: String? = nil, model: String? = nil,
    minAwayMinutes: Int = defaultMinAwayMinutes,
    minMessages: Int = defaultMinMessages
  ) {
    self.enabled = enabled
    self.engine = engine
    self.provider = provider
    self.endpoint = endpoint
    self.model = model ?? provider.presetModel
    self.minAwayMinutes = Self.capped(minAway: minAwayMinutes)
    self.minMessages = max(1, minMessages)
  }

  private static func capped(minAway minutes: Int) -> Int {
    min(max(minutes, minAwayMinutesRange.lowerBound), minAwayMinutesRange.upperBound)
  }

  private enum Key {
    static let enabled = "enabled"
    static let engine = "engine"
    static let provider = "provider"
    static let endpoint = "endpoint"
    static let model = "model"
    static let minAwayMinutes = "minAwayMinutes"
    static let minMessages = "minMessages"
  }

  /// Reads the `summary` object; wrong-typed or unknown fields read as their default. An engine
  /// this version does not know reads as `counts`, so a typo never sends messages to the endpoint.
  init(value: ConfigValue?) {
    let object = value?.objectValue ?? [:]
    let endpoint = object[Key.endpoint]?.stringValue?.trimmingCharacters(in: .whitespaces)
    let model = object[Key.model]?.stringValue?.trimmingCharacters(in: .whitespaces)
    self.init(
      enabled: object[Key.enabled]?.isTrue ?? false,
      engine: object[Key.engine].map {
        $0.stringValue.flatMap(SummaryEngine.init(rawValue:)) ?? .counts
      } ?? .auto,
      provider: object[Key.provider]?.stringValue.flatMap(SummaryProvider.init(rawValue:))
        ?? .anthropic,
      endpoint: endpoint.flatMap { $0.isEmpty ? nil : $0 },
      model: model.flatMap { $0.isEmpty ? nil : $0 },
      minAwayMinutes: object[Key.minAwayMinutes]?.intValue ?? Self.defaultMinAwayMinutes,
      minMessages: object[Key.minMessages]?.intValue ?? Self.defaultMinMessages)
  }

  /// Picks a preset: endpoint and model change with it. `custom` keeps the endpoint.
  public mutating func select(_ provider: SummaryProvider) {
    self.provider = provider
    endpoint = provider.presetEndpoint ?? endpoint
    model = provider.presetModel
  }

  /// The defaults of provider, endpoint and model.
  public mutating func resetProvider() {
    provider = .anthropic
    endpoint = nil
    model = provider.presetModel
  }

  /// Where a key that names no address yet belongs when the provider changes.
  public var keyHome: String? { endpoint ?? provider.presetEndpoint }

  /// The JSON to write, or nil when every field is at its default.
  var configValue: ConfigValue? {
    var object: [String: ConfigValue] = [:]
    if enabled { object[Key.enabled] = .bool(true) }
    if engine != .auto { object[Key.engine] = .string(engine.rawValue) }
    if provider != .anthropic { object[Key.provider] = .string(provider.rawValue) }
    if let endpoint, !endpoint.isEmpty { object[Key.endpoint] = .string(endpoint) }
    if model != provider.presetModel { object[Key.model] = .string(model) }
    if minAwayMinutes != Self.defaultMinAwayMinutes {
      object[Key.minAwayMinutes] = .int(minAwayMinutes)
    }
    if minMessages != Self.defaultMinMessages { object[Key.minMessages] = .int(minMessages) }
    return object.isEmpty ? nil : .object(object)
  }
}

/// What a summary endpoint address may look like.
public enum SummaryEndpoint {
  /// The address as stored: trimmed, without trailing slashes or a pasted `/v1/messages` or
  /// `/chat/completions`. Nil for anything that is not an http(s) URL with a host.
  public static func normalized(_ text: String) -> String? {
    var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    while value.hasSuffix("/") { value.removeLast() }
    for path in ["/v1/messages", "/chat/completions"] where value.hasSuffix(path) {
      value.removeLast(path.count)
    }
    while value.hasSuffix("/") { value.removeLast() }
    guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", let host = url.host(), !host.isEmpty
    else { return nil }
    return value
  }

  /// The host, unless it is this Mac: where the messages' text goes.
  public static func remoteHost(_ text: String) -> String? {
    guard let host = URL(string: text)?.host()?.lowercased(), !isLoopback(host) else { return nil }
    return host
  }

  private static func isLoopback(_ host: String) -> Bool {
    ["localhost", "127.0.0.1", "::1"].contains(host)
  }

  /// Whether messages and a key may travel to this address: https, loopback, or the opt-in.
  public static func isSecure(_ text: String, allowInsecure: Bool) -> Bool {
    guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
    if scheme == "https" || allowInsecure { return true }
    return isLoopback(url.host()?.lowercased() ?? "")
  }
}
