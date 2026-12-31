import Foundation
import NtfyCore
import Testing

@testable import NtfyClient

@Suite struct ChatCompletionsSummarizerTests {
  private let json = ["Content-Type": "application/json"]
  private let rest = SummaryPrompt.sample(now: Date(timeIntervalSince1970: 1_700_000_000))

  private func reply(_ text: String) -> Stub {
    let line =
      #"{"id":"c1","object":"chat.completion","choices":[{"index":0,"message":"#
      + #"{"role":"assistant","content":"\#(text)"},"finish_reason":"stop"}]}"#
    return Stub(headers: json, lines: [line])
  }

  /// A preset's adapter as the app builds it, with the preset's host swapped for a stub's.
  private func summarizer(
    _ provider: SummaryProvider, key: String?, base: URL, model: String? = nil,
    allowInsecure: Bool = false
  ) throws -> ChatCompletionsSummarizer {
    var url = base
    if let preset = provider.presetEndpoint {
      var parts = try #require(URLComponents(string: preset))
      parts.scheme = base.scheme
      parts.host = base.host()
      parts.port = nil
      url = try #require(parts.url)
    }
    return ChatCompletionsSummarizer(
      endpoint: url, apiKey: key, model: model ?? provider.presetModel,
      reasoningEffort: provider.reasoningEffort, allowInsecure: allowInsecure, timeout: 30,
      session: StubURLProtocol.session())
  }

  private func body(_ request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody ?? request.bodyStreamData())
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  struct Preset: Sendable {
    let provider: SummaryProvider
    let url: String
    let path: String
    let model: String
    var effort: String?
  }

  private static let presets = [
    Preset(
      provider: .openai, url: "https://api.openai.com/v1", path: "/v1/chat/completions",
      model: "gpt-6-luna", effort: "none"),
    Preset(
      provider: .gemini, url: "https://generativelanguage.googleapis.com/v1beta/openai",
      path: "/v1beta/openai/chat/completions", model: "gemini-3.5-flash-lite"),
    Preset(
      provider: .ollama, url: "http://127.0.0.1:11434/v1", path: "/v1/chat/completions",
      model: "llama"),
    Preset(
      provider: .lmstudio, url: "http://127.0.0.1:1234/v1", path: "/v1/chat/completions",
      model: "llama"),
    Preset(provider: .custom, url: "", path: "/chat/completions", model: "llama"),
  ]

  @Test(arguments: presets) func theRequestIsExactlyThePresets(_ preset: Preset) async throws {
    #expect(preset.provider.presetEndpoint ?? "" == preset.url)
    let base = StubURLProtocol.register(reply("All quiet."))
    let configured = preset.provider.presetModel.isEmpty ? preset.model : nil
    let key = preset.provider.takesKey ? "sk-test" : nil
    let text = try await summarizer(preset.provider, key: key, base: base, model: configured)
      .line(rest)
    #expect(text == "All quiet.")
    let requests = StubURLProtocol.requests(for: base)
    #expect(requests.count == 1)
    let sent = try #require(requests.first)
    #expect(sent.httpMethod == "POST")
    #expect(sent.url?.path == preset.path)
    #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(sent.value(forHTTPHeaderField: "Authorization") == key.map { "Bearer \($0)" })
    #expect(sent.value(forHTTPHeaderField: "x-api-key") == nil)
    var payload = try body(sent)
    let messages = try #require(payload.removeValue(forKey: "messages") as? [[String: String]])
    #expect(
      messages == [
        ["role": "system", "content": SummaryPrompt.system],
        ["role": "user", "content": SummaryPrompt.content(for: rest)],
      ])
    var expected = ["model": preset.model]
    expected["reasoning_effort"] = preset.effort
    #expect(payload as? [String: String] == expected)
  }

  @Test func withoutAModelTheServersFirstOneThatIsNoEmbeddingIsAsked() async throws {
    let list =
      #"{"object":"list","data":[{"id":"nomic-Embed-text"},{"id":"llama"},{"id":"qwen"}]}"#
    let base = StubURLProtocol.register(Stub(headers: json, lines: [list]))
    // The stub answers both requests with the list, so the second one finds no line in it.
    await #expect(throws: NtfyError.invalidResponse("undecodable response")) {
      try await summarizer(.ollama, key: nil, base: base).line(rest)
    }
    let sent = StubURLProtocol.requests(for: base)
    #expect(sent.map(\.httpMethod) == ["GET", "POST"])
    #expect(sent.map { $0.url?.path } == ["/v1/models", "/v1/chat/completions"])
    #expect(try body(#require(sent.last))["model"] as? String == "llama")
  }

  @Test func aServerWithoutAChatModelSaysSo() async throws {
    let base = StubURLProtocol.register(
      Stub(headers: json, lines: [#"{"data":[{"id":"text-embedding-small"}]}"#]))
    await #expect(throws: NtfyError.invalidResponse("the server lists no model; set summary.model"))
    {
      try await summarizer(.lmstudio, key: nil, base: base).line(rest)
    }
    #expect(StubURLProtocol.requests(for: base).count == 1)
  }

  @Test func aRedirectIsNeverFollowed() async throws {
    let target = try #require(URL(string: "https://elsewhere.test/v1/chat/completions"))
    let base = StubURLProtocol.register(Stub(status: 302, headers: json, redirectTo: target))
    await #expect(throws: NtfyError.redirected) {
      try await summarizer(.openai, key: "sk-test", base: base).line(rest)
    }
    #expect(StubURLProtocol.requests(for: target).isEmpty)
  }

  @Test(arguments: [nil, "sk-test"]) func plainHttpToAnotherHostIsRefused(key: String?) async throws
  {
    let base = StubURLProtocol.register(reply("ok"), scheme: "http")
    await #expect(throws: NtfyError.insecureServer) {
      try await summarizer(.custom, key: key, base: base, model: "llama").line(rest)
    }
    #expect(StubURLProtocol.requests(for: base).isEmpty)
    let allowed = try summarizer(
      .custom, key: key, base: base, model: "llama", allowInsecure: true)
    #expect(try await allowed.line(rest) == "ok")
  }

  @Test func errorsAreMappedAsForAnthropic() async throws {
    let rejected = StubURLProtocol.register(Stub(status: 401, headers: json))
    await #expect(throws: NtfyError.unauthorized) {
      try await summarizer(.openai, key: "sk-test", base: rejected).line(rest)
    }
    let unknown = StubURLProtocol.register(
      Stub(status: 404, headers: json, lines: [#"{"error":{"message":"model: nope"}}"#]))
    await #expect(throws: NtfyError.invalidResponse("HTTP 404: model: nope")) {
      try await summarizer(.openai, key: "sk-test", base: unknown).line(rest)
    }
    let empty = StubURLProtocol.register(Stub(headers: json, lines: [#"{"choices":[]}"#]))
    await #expect(throws: NtfyError.invalidResponse("no text in the response")) {
      try await summarizer(.openai, key: "sk-test", base: empty).line(rest)
    }
  }

  @Test func theFactoryPicksTheAdapterByProvider() {
    let url = "https://gw.example.com/v1/chat/completions"
    let chat = SummaryAdapter.make(
      provider: .custom, endpoint: url, key: nil, model: "", allowInsecure: false)
    #expect(chat is ChatCompletionsSummarizer)
    let anthropic = SummaryAdapter.make(
      provider: .anthropic, endpoint: url, key: "k", model: "m", allowInsecure: false)
    #expect(anthropic is AnthropicSummarizer)
    #expect(
      SummaryAdapter.make(
        provider: .anthropic, endpoint: url, key: nil, model: "m", allowInsecure: false) == nil)
  }
}
