import Foundation
import NtfyCore

private struct ChatTurn: Encodable {
  let role: String
  let content: String
}

private struct ChatRequest: Encodable {
  let model: String
  let messages: [ChatTurn]
  let reasoningEffort: String?

  private enum CodingKeys: String, CodingKey {
    case model, messages
    case reasoningEffort = "reasoning_effort"
  }
}

private struct ReplyMessage: Decodable {
  let content: String?
}

private struct ChatReply: Decodable {
  struct Choice: Decodable { let message: ReplyMessage }

  let choices: [Choice]
}

private struct ModelList: Decodable {
  struct Model: Decodable { let id: String }
  let data: [Model]
}

/// `MessageSummarizing` over the OpenAI chat completions API: one non-streamed
/// `POST <endpoint>/chat/completions`, preceded by `GET <endpoint>/models` when no model is set.
///
/// Without a key no `Authorization` header is sent. The messages' text travels only over https, to a
/// loopback host or with an explicit `allowInsecure`, key or not; redirects are never followed.
public struct ChatCompletionsSummarizer: MessageSummarizing {
  private let endpoint: URL
  private let apiKey: String?
  private let model: String
  private let reasoningEffort: String?
  private let allowInsecure: Bool
  private let timeout: TimeInterval
  private let session: URLSession

  public init(
    endpoint: URL, apiKey: String?, model: String, reasoningEffort: String? = nil,
    allowInsecure: Bool = false, timeout: TimeInterval = AnthropicSummarizer.timeout,
    session: URLSession = URLSession(configuration: .ephemeral)
  ) {
    self.endpoint = endpoint
    self.apiKey = apiKey
    self.model = model
    self.reasoningEffort = reasoningEffort
    self.allowInsecure = allowInsecure
    self.timeout = timeout
    self.session = session
  }

  public func line(_ rest: [MessageGroup]) async throws(NtfyError) -> String {
    let model = model.isEmpty ? try await firstModel() : model
    let body = ChatRequest(
      model: model,
      messages: [
        ChatTurn(role: "system", content: SummaryPrompt.system),
        ChatTurn(role: "user", content: SummaryPrompt.content(for: rest)),
      ],
      reasoningEffort: reasoningEffort)
    let encoded: Data
    do {
      encoded = try JSONEncoder().encode(body)
    } catch {
      throw .invalidResponse("unencodable request")
    }
    let reply: ChatReply = try await send("chat/completions", body: encoded)
    guard let text = reply.choices.first?.message.content, !text.isEmpty else {
      throw .invalidResponse("no text in the response")
    }
    return text
  }

  /// The first model the server lists that is not an embedding model.
  private func firstModel() async throws(NtfyError) -> String {
    let list: ModelList = try await send("models", body: nil)
    guard let found = list.data.first(where: { !$0.id.lowercased().contains("embed") }) else {
      throw .invalidResponse("the server lists no model; set summary.model")
    }
    return found.id
  }

  /// A POST when there is a body, else a GET.
  private func send<Reply: Decodable>(
    _ path: String, body: Data?
  ) async throws(NtfyError) -> Reply {
    // A token is always named, so plain http is refused without a key too.
    let url = try ServerEndpoint.url(
      base: endpoint, path: path, token: apiKey ?? "", allowInsecure: allowInsecure)
    var request = URLRequest.authorized(url, token: apiKey, timeout: timeout)
    if let body {
      request.httpMethod = "POST"
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let data: Data
    do {
      let (received, response) = try await session.data(for: request, delegate: RedirectRefuser())
      try SummaryResponse.validate(response, body: received, requested: url)
      data = received
    } catch {
      throw ServerResponse.error(from: error)
    }
    guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
      throw .invalidResponse("undecodable response")
    }
    return reply
  }
}
