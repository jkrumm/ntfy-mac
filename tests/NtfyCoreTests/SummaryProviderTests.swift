import Testing

@testable import NtfyCore

@Suite struct SummaryProviderTests {
  private func read(_ fields: [String: ConfigValue]) -> SummarySettings {
    SummarySettings(value: .object(fields))
  }

  @Test func aConfigWithoutAProviderIsAnthropicWithItsSavedEndpoint() {
    let settings = read(["endpoint": .string("https://gw.example.com/anthropic")])
    #expect(settings.provider == .anthropic)
    #expect(settings.endpoint == "https://gw.example.com/anthropic")
    #expect(settings.model == SummarySettings.defaultModel)
  }

  @Test(arguments: [SummaryProvider.ollama, .lmstudio, .custom])
  func aMissingModelStaysEmptyWhereTheServerDecides(_ provider: SummaryProvider) {
    #expect(read(["provider": .string(provider.rawValue)]).model.isEmpty)
  }

  @Test(arguments: SummaryProvider.allCases) func whatIsWrittenReadsBack(
    _ provider: SummaryProvider
  ) {
    var settings = SummarySettings()
    settings.select(provider)
    #expect(SummarySettings(value: settings.configValue) == settings)
  }

  @Test func aPresetSetsEndpointAndModelAndCustomKeepsTheEndpoint() {
    var settings = SummarySettings()
    settings.select(.openai)
    #expect(settings.endpoint == "https://api.openai.com/v1")
    #expect(settings.model == "gpt-6-luna")
    settings.select(.custom)
    #expect(settings.endpoint == "https://api.openai.com/v1")
    #expect(settings.model.isEmpty)
    settings.resetProvider()
    #expect(settings == SummarySettings())
  }

  @Test func aPastedChatPathIsStripped() {
    #expect(
      SummaryEndpoint.normalized("http://127.0.0.1:1234/v1/chat/completions/")
        == "http://127.0.0.1:1234/v1")
  }

  @Test func onlyAnotherHostIsNamed() {
    #expect(SummaryEndpoint.remoteHost("http://127.0.0.1:11434/v1") == nil)
    #expect(SummaryEndpoint.remoteHost("https://api.openai.com/v1") == "api.openai.com")
  }
}
