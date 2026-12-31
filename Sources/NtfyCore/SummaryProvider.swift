/// Which API the summary endpoint speaks, and the preset a choice of it fills in.
public enum SummaryProvider: String, Sendable, Hashable, CaseIterable {
  case openai, gemini, anthropic, ollama, lmstudio
  /// Any other address that speaks the OpenAI chat completions API.
  case custom

  public var title: String {
    switch self {
    case .openai: "OpenAI"
    case .gemini: "Gemini"
    case .anthropic: "Anthropic"
    case .ollama: "Ollama"
    case .lmstudio: "LM Studio"
    case .custom: "Custom"
    }
  }

  /// The preset's base address; nil for `custom`.
  public var presetEndpoint: String? {
    switch self {
    case .openai: "https://api.openai.com/v1"
    case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
    case .anthropic: "https://api.anthropic.com"
    case .ollama: "http://127.0.0.1:11434/v1"
    case .lmstudio: "http://127.0.0.1:1234/v1"
    case .custom: nil
    }
  }

  /// Empty where the server's own list decides.
  public var presetModel: String {
    switch self {
    case .openai: "gpt-6-luna"
    case .gemini: "gemini-3.5-flash-lite"
    case .anthropic: SummarySettings.defaultModel
    case .ollama, .lmstudio, .custom: ""
    }
  }

  /// The one field the preset adds to a chat completions request: one line needs no reasoning.
  public var reasoningEffort: String? { self == .openai ? "none" : nil }

  /// Whether a saved key is ever sent; the local servers get none.
  public var takesKey: Bool { self != .ollama && self != .lmstudio }

  /// Whether nothing can be asked without a key.
  public var needsKey: Bool { self == .openai || self == .gemini || self == .anthropic }
}
