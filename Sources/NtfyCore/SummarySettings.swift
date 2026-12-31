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

  public var enabled: Bool
  public var engine: SummaryEngine
  /// Base URL of an Anthropic-compatible API (`https://api.anthropic.com`, or a gateway prefix
  /// such as `https://gateway.example.com/anthropic`); `/v1/messages` is appended.
  public var endpoint: String?
  public var model: String
  /// Away for at least this long, then the digest.
  public var minAwayMinutes: Int
  /// Ignored since a digest is posted only for something open; kept so a written value survives.
  public var minMessages: Int

  public init(
    enabled: Bool = false, engine: SummaryEngine = .auto, endpoint: String? = nil,
    model: String = defaultModel, minAwayMinutes: Int = defaultMinAwayMinutes,
    minMessages: Int = defaultMinMessages
  ) {
    self.enabled = enabled
    self.engine = engine
    self.endpoint = endpoint
    self.model = model
    self.minAwayMinutes = max(0, minAwayMinutes)
    self.minMessages = max(1, minMessages)
  }

  private enum Key {
    static let enabled = "enabled"
    static let engine = "engine"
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
      endpoint: endpoint.flatMap { $0.isEmpty ? nil : $0 },
      model: model.flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultModel,
      minAwayMinutes: object[Key.minAwayMinutes]?.intValue ?? Self.defaultMinAwayMinutes,
      minMessages: object[Key.minMessages]?.intValue ?? Self.defaultMinMessages)
  }

  /// The JSON to write, or nil when every field is at its default.
  var configValue: ConfigValue? {
    var object: [String: ConfigValue] = [:]
    if enabled { object[Key.enabled] = .bool(true) }
    if engine != .auto { object[Key.engine] = .string(engine.rawValue) }
    if let endpoint, !endpoint.isEmpty { object[Key.endpoint] = .string(endpoint) }
    if model != Self.defaultModel { object[Key.model] = .string(model) }
    if minAwayMinutes != Self.defaultMinAwayMinutes {
      object[Key.minAwayMinutes] = .int(minAwayMinutes)
    }
    if minMessages != Self.defaultMinMessages { object[Key.minMessages] = .int(minMessages) }
    return object.isEmpty ? nil : .object(object)
  }
}

/// What a summary endpoint address may look like.
public enum SummaryEndpoint {
  /// The address as stored: trimmed, without trailing slashes or a pasted `/v1/messages`. Nil for
  /// anything that is not an http(s) URL with a host.
  public static func normalized(_ text: String) -> String? {
    var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    while value.hasSuffix("/") { value.removeLast() }
    if value.hasSuffix("/v1/messages") { value.removeLast("/v1/messages".count) }
    while value.hasSuffix("/") { value.removeLast() }
    guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", let host = url.host(), !host.isEmpty
    else { return nil }
    return value
  }

  /// Whether the key may travel to this address: https, loopback, or the explicit opt-in.
  public static func isSecure(_ text: String, allowInsecure: Bool) -> Bool {
    guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
    if scheme == "https" || allowInsecure { return true }
    return ["localhost", "127.0.0.1", "::1"].contains(url.host()?.lowercased() ?? "")
  }
}
