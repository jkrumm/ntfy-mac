import Foundation
import NtfyCore

/// The one factory of the summary endpoint's adapters, for every composition root.
public enum SummaryAdapter {
  /// Nil when the endpoint is not a usable address, or Anthropic has no key.
  public static func make(
    provider: SummaryProvider, endpoint: String, key: String?, model: String, allowInsecure: Bool
  ) -> (any MessageSummarizing)? {
    guard provider != .anthropic else {
      guard let key else { return nil }
      return AnthropicSummarizer.make(
        endpoint: endpoint, key: key, model: model, allowInsecure: allowInsecure)
    }
    guard let normalized = SummaryEndpoint.normalized(endpoint), let url = URL(string: normalized)
    else { return nil }
    return ChatCompletionsSummarizer(
      endpoint: url, apiKey: key, model: model, reasoningEffort: provider.reasoningEffort,
      allowInsecure: allowInsecure)
  }
}

private struct APIErrorDetail: Decodable {
  let message: String?
}

private struct APIError: Decodable {
  let error: APIErrorDetail?
}

/// Status rules of both summary adapters.
enum SummaryResponse {
  /// The shared status rules, except that a 4xx names its reason: the user fixes the model name or
  /// the request size from it.
  static func validate(
    _ response: URLResponse, body: Data, requested: URL
  ) throws(NtfyError) {
    if let http = response as? HTTPURLResponse, (400..<500).contains(http.statusCode),
      ![401, 403, 429].contains(http.statusCode)
    {
      let message = (try? JSONDecoder().decode(APIError.self, from: body))?.error?.message
      let reason = message.map { String($0.prefix(200)) }
      throw .invalidResponse("HTTP \(http.statusCode)" + (reason.map { ": \($0)" } ?? ""))
    }
    try ServerResponse.validate(response, requested: requested)
  }
}
