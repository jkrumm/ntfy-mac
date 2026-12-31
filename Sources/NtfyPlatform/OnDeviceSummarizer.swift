import NtfyCore

#if canImport(FoundationModels)
  import FoundationModels

  /// `MessageSummarizing` over the language model of this Mac: free, and nothing leaves it. Every
  /// line gets a fresh session, so one digest never colours the next.
  @available(macOS 26, *)
  struct OnDeviceSummarizer: MessageSummarizing {
    /// Alerts talk of failures and attacks; the default guardrails would refuse to reword them.
    static let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)

    func line(_ rest: [MessageGroup]) async throws(NtfyError) -> String {
      let session = LanguageModelSession(model: Self.model, instructions: SummaryPrompt.system)
      do {
        return try await session.respond(to: SummaryPrompt.content(for: rest)).content
      } catch {
        throw .invalidResponse("the model of this Mac: \(error.localizedDescription)")
      }
    }
  }
#endif

/// The language model of this Mac, on every macOS the app runs on.
public enum OnDeviceModel {
  /// Whether it can be asked now: macOS 26 or later, with Apple Intelligence on and its model
  /// loaded.
  public static var isAvailable: Bool {
    #if canImport(FoundationModels)
      if #available(macOS 26, *) { return OnDeviceSummarizer.model.availability == .available }
    #endif
    return false
  }

  /// nil unless it can be asked now.
  public static func summarizer() -> (any MessageSummarizing)? {
    #if canImport(FoundationModels)
      if #available(macOS 26, *), isAvailable { return OnDeviceSummarizer() }
    #endif
    return nil
  }
}
