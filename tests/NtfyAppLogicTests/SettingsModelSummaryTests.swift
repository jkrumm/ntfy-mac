import Foundation
import NtfyAppLogic
import NtfyCore
import NtfyTesting
import Testing

@MainActor @Suite struct SettingsModelSummaryTests {
  @Test func theEndpointIsNormalizedAndSaved() async {
    let rig = SettingsRig()
    await rig.model.reload()
    rig.model.summaryEndpointText = " https://gw.example.com/anthropic/ "
    await rig.model.commitSummaryEndpoint()
    #expect(await rig.current.summary.endpoint == "https://gw.example.com/anthropic")
    #expect(rig.model.summaryEndpointText == "https://gw.example.com/anthropic")
  }

  @Test func anEmptyEndpointClearsIt() async {
    let rig = SettingsRig()
    await rig.edit { $0.summary.endpoint = "https://gw.example.com" }
    await rig.model.reload()
    rig.model.summaryEndpointText = ""
    await rig.model.commitSummaryEndpoint()
    #expect(await rig.current.summary.endpoint == nil)
  }

  @Test(arguments: ["not a url", "ftp://x.example.com", "http://gw.example.com"])
  func anUnusableEndpointIsRefusedAndNothingIsWritten(text: String) async {
    let rig = SettingsRig()
    await rig.model.reload()
    rig.model.summaryEndpointText = text
    await rig.model.commitSummaryEndpoint()
    #expect(await rig.current.summary.endpoint == nil)
    #expect(rig.model.notice != nil)
  }

  @Test func plainHttpPassesWithTheOptIn() async {
    let rig = SettingsRig()
    await rig.edit { $0.allowInsecure = true }
    await rig.model.reload()
    rig.model.summaryEndpointText = "http://gw.example.com"
    await rig.model.commitSummaryEndpoint()
    #expect(await rig.current.summary.endpoint == "http://gw.example.com")
  }

  @Test func anEmptyModelRestoresTheDefault() async {
    let rig = SettingsRig()
    await rig.edit { $0.summary.model = "haiku" }
    await rig.model.reload()
    rig.model.summaryModelText = " "
    await rig.model.commitSummaryModel()
    #expect(await rig.current.summary.model == SummarySettings.defaultModel)
  }

  @Test func pickingAProviderWritesItsPresetAndDropsTheTypedKey() async {
    let rig = SettingsRig()
    await rig.edit { $0.summary.endpoint = "https://gw.example.com" }
    await rig.summaryKeys.setToken("door")
    await rig.model.reload()
    rig.model.summaryKeyText = "typed"
    await rig.model.setSummaryProvider(.ollama)
    #expect(await rig.current.summary.endpoint == "http://127.0.0.1:11434/v1")
    #expect(rig.model.summaryEndpointText == "http://127.0.0.1:11434/v1")
    #expect(rig.model.summaryModelText.isEmpty)
    #expect(rig.model.summaryKeyText.isEmpty)
    #expect(await rig.summaryKeys.token() == "door\nhttps://gw.example.com")
    #expect(rig.model.summaryEngineNote == "Written by the model server on this Mac.")
  }

  @Test func aKeyForAnOwnServerWithoutAnAddressReachesNoPreset() async {
    let rig = SettingsRig()
    await rig.edit { $0.summary.select(.custom) }
    await rig.summaryKeys.setToken("door")
    await rig.model.reload()
    await rig.model.setSummaryProvider(.openai)
    await rig.model.testSummary()
    #expect(
      rig.model.summaryTest
        == .failed("The saved key is for another endpoint. Enter the key for this one."))
    #expect(await rig.summarizer.calls.isEmpty)
  }

  @Test func theLimitsAreEnforced() async {
    let rig = SettingsRig()
    await rig.model.reload()
    await rig.model.setSummaryMinAwayMinutes(-1)
    #expect(await rig.current.summary.minAwayMinutes == 60)
    #expect(rig.model.notice != nil)
  }

  @Test func theKeyGoesToItsOwnStoreAndNeverToTheFileOrTheToken() async {
    let rig = SettingsRig(token: "tk_old")
    await rig.model.reload()
    rig.model.summaryKeyText = " sk-secret \n"
    await rig.model.saveSummaryKey()
    #expect(await rig.summaryKeys.token() == "sk-secret")
    #expect(await rig.secrets.token() == "tk_old")
    #expect(rig.model.hasSummaryKey)
    #expect(rig.model.summaryKeyText.isEmpty)
    await rig.model.clearSummaryKey()
    #expect(await rig.summaryKeys.token() == nil)
    #expect(!rig.model.hasSummaryKey)
  }

  @Test(arguments: [
    (SummaryEngine.auto, true, "Written on this Mac. Free. Nothing leaves this Mac."),
    (.auto, false, "Apple Intelligence is off on this Mac. You get the facts."),
    (.device, true, "Free. Nothing leaves this Mac."),
    (.device, false, "Apple Intelligence is off on this Mac. You get the facts."),
    (.endpoint, true, "The endpoint or its key is missing. You get the facts."),
    (.counts, true, "You get the facts."),
  ])
  func theNoteSaysWhoWritesTheLine(engine: SummaryEngine, deviceModel: Bool, note: String) async {
    let rig = SettingsRig(deviceModel: deviceModel)
    await rig.model.reload()
    await rig.model.setSummaryEngine(engine)
    #expect(rig.model.summaryEngineNote == note)
  }

  @Test(arguments: [SummaryEngine.auto, .endpoint])
  func theNoteSaysWhenMessagesGoToTheEndpoint(engine: SummaryEngine) async {
    let rig = SettingsRig(deviceModel: true)
    await rig.edit { $0.summary.endpoint = "https://gw.example.com" }
    await rig.summaryKeys.setToken("door")
    await rig.model.reload()
    await rig.model.setSummaryEngine(engine)
    #expect(
      rig.model.summaryEngineNote
        == "Titles and the start of routine messages go to gw.example.com.")
  }

  @Test func theTestSendsOneTinyRequestAndShowsTheAnswer() async {
    let rig = SettingsRig()
    await rig.model.reload()
    await rig.summaryKeys.setToken("door")
    rig.model.summaryEndpointText = "https://gw.example.com/anthropic"
    rig.model.summaryModelText = "haiku"
    await rig.model.testSummary()
    #expect(rig.model.summaryTest == .succeeded("summary"))
    #expect(await rig.summarizer.calls.count == 1)
    #expect(await rig.summarizer.calls.first?.count == 1)
    // What was tested is what is saved.
    #expect(await rig.current.summary.endpoint == "https://gw.example.com/anthropic")
    #expect(await rig.current.summary.model == "haiku")
  }

  @Test func theTestExplainsWhyItFailed() async {
    let rig = SettingsRig()
    await rig.model.reload()
    await rig.summaryKeys.setToken("door")
    rig.model.summaryEndpointText = "https://gw.example.com"
    await rig.summarizer.setOutcome(.failure(.unauthorized))
    await rig.model.testSummary()
    #expect(rig.model.summaryTest == .failed("The endpoint rejected the key."))
  }

  @Test func theTestNeedsAnEndpointAndAKey() async {
    let rig = SettingsRig()
    await rig.model.reload()
    await rig.model.testSummary()
    #expect(rig.model.summaryTest == .failed("Enter an endpoint first."))
    rig.model.summaryEndpointText = "https://gw.example.com"
    await rig.model.testSummary()
    #expect(rig.model.summaryTest == .failed("Store the key first."))
    #expect(await rig.summarizer.calls.isEmpty)
  }

  @Test func theTestStopsOnARefusedEndpointAndCallsNobody() async {
    let rig = SettingsRig()
    await rig.edit { $0.summary.endpoint = "https://saved.example.com" }
    await rig.summaryKeys.setToken("door")
    await rig.model.reload()
    rig.model.summaryEndpointText = "http://typed.example.com"
    await rig.model.testSummary()
    #expect(
      rig.model.summaryTest
        == .failed("A plain http endpoint would send messages and key unprotected. Use https."))
    #expect(await rig.summarizer.calls.isEmpty)
    #expect(await rig.current.summary.endpoint == "https://saved.example.com")
  }

  @Test(arguments: [
    "https://other.example.com", "https://gw.example.com:8443",
  ])
  func aSavedKeyNeverReachesAnotherOrigin(other: String) async {
    let rig = SettingsRig()
    await rig.model.reload()
    rig.model.summaryEndpointText = "https://gw.example.com"
    rig.model.summaryKeyText = "sk-typed"
    await rig.model.testSummary()
    #expect(await rig.summarizer.calls.count == 1)

    rig.model.summaryEndpointText = other
    await rig.model.testSummary()
    #expect(await rig.summarizer.calls.count == 1)
    #expect(rig.model.isSummaryKeyElsewhere)
    #expect(
      rig.model.summaryTest
        == .failed("The saved key is for another endpoint. Enter the key for this one."))

    rig.model.summaryKeyText = "sk-other"
    await rig.model.testSummary()
    #expect(await rig.summarizer.calls.count == 2)
    #expect(!rig.model.isSummaryKeyElsewhere)
  }

  @Test(arguments: ["https://other.example.com", ""])
  func aKeyWithoutAnEndpointStaysWithTheOneConfiguredBefore(next: String) async {
    let rig = SettingsRig()
    await rig.edit { $0.summary.endpoint = "https://gw.example.com" }
    await rig.summaryKeys.setToken("door")
    await rig.model.reload()
    rig.model.summaryEndpointText = next
    await rig.model.commitSummaryEndpoint()
    rig.model.summaryEndpointText = "https://other.example.com"
    await rig.model.testSummary()
    #expect(await rig.summarizer.calls.isEmpty)
  }

  @Test func theSameOriginKeepsTheKey() async {
    let rig = SettingsRig()
    await rig.edit { $0.summary.endpoint = "https://gw.example.com/a" }
    await rig.summaryKeys.setToken("door")
    await rig.model.reload()
    rig.model.summaryEndpointText = "https://GW.example.com:443/b"
    await rig.model.testSummary()
    #expect(await rig.summarizer.calls.count == 1)
  }

  @Test func theTestSavesATypedKeyFirst() async {
    let rig = SettingsRig()
    await rig.model.reload()
    rig.model.summaryEndpointText = "https://gw.example.com"
    rig.model.summaryKeyText = "sk-typed"
    await rig.model.testSummary()
    #expect(await rig.summaryKeys.token() == "sk-typed\nhttps://gw.example.com")
    #expect(rig.model.summaryTest == .succeeded("summary"))
  }
}
