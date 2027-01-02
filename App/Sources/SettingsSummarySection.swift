import BasaltCore
import NtfyAppLogic
import NtfyCore
import SwiftUI

struct SettingsSummarySection: View {
  @Bindable var model: SettingsModel

  var body: some View {
    Form {
      Section {
        Toggle(
          settingLabel(.summaryEnabled),
          isOn: Binding(
            get: { model.config.summary.enabled },
            set: { value in Task { await model.setSummaryEnabled(value) } })
        )
        .macTooltip(Tooltips.setting(.summaryEnabled))
      } footer: {
        Text(
          "When you come back, one notification appears only if something open is new. "
            + "Otherwise the menu bar panel says how many messages came."
        )
      }
      Section {
        Picker(
          settingLabel(.summaryEngine),
          selection: Binding(
            get: { model.config.summary.engine },
            set: { value in Task { await model.setSummaryEngine(value) } })
        ) {
          Text("Automatic").tag(SummaryEngine.auto)
          Text("This Mac").tag(SummaryEngine.device)
          Text("Endpoint").tag(SummaryEngine.endpoint)
          Text("None").tag(SummaryEngine.counts)
        }
        .macTooltip(Tooltips.setting(.summaryEngine))
      } footer: {
        Text(
          "One line about the routine messages, marked ✦, when three or more kinds came. "
            + model.summaryEngineNote
        )
      }
      if asksEndpoint {
        endpointSection
      }
      Section("When") {
        Stepper(
          "\(settingLabel(.summaryMinAwayMinutes)): \(model.config.summary.minAwayMinutes)",
          value: Binding(
            get: { model.config.summary.minAwayMinutes },
            set: { value in Task { await model.setSummaryMinAwayMinutes(value) } }),
          in: 0...600, step: 5
        )
        .macTooltip(Tooltips.setting(.summaryMinAwayMinutes))
      }
    }
    .formStyle(.grouped)
  }

  private var asksEndpoint: Bool {
    [.auto, .endpoint].contains(model.config.summary.engine)
  }

  private var provider: SummaryProvider { model.config.summary.provider }

  private var endpointSection: some View {
    Section("Endpoint") {
      Picker(
        settingLabel(.summaryProvider),
        selection: Binding(
          get: { provider },
          set: { value in Task { await model.setSummaryProvider(value) } })
      ) {
        ForEach(SummaryProvider.allCases, id: \.self) { Text($0.title).tag($0) }
      }
      .macTooltip(Tooltips.setting(.summaryProvider))
      TextField(
        settingLabel(.summaryEndpoint), text: $model.summaryEndpointText,
        prompt: Text(provider.presetEndpoint ?? "https://example.com/v1")
      )
      .autocorrectionDisabled()
      .onSubmit { Task { await model.commitSummaryEndpoint() } }
      .macTooltip(Tooltips.setting(.summaryEndpoint))
      if provider.takesKey {
        SecureField(
          settingLabel(.summaryKey), text: $model.summaryKeyText,
          prompt: Text(keyPrompt)
        )
        .onSubmit { Task { await model.saveSummaryKey() } }
        .macTooltip(Tooltips.setting(.summaryKey))
      }
      TextField(
        settingLabel(.summaryModel), text: $model.summaryModelText,
        prompt: Text("The server's first model")
      )
      .autocorrectionDisabled()
      .onSubmit { Task { await model.commitSummaryModel() } }
      .macTooltip(Tooltips.setting(.summaryModel))
      HStack {
        Button("Save") {
          Task {
            guard await model.commitSummaryEndpoint() else { return }
            await model.commitSummaryModel()
            await model.saveSummaryKey()
          }
        }
        .macTooltip(Tooltips.saveSummary())
        if provider.takesKey {
          Button("Remove key") { Task { await model.clearSummaryKey() } }
            .disabled(!model.hasSummaryKey)
            .macTooltip(Tooltips.removeSummaryKey(enabled: model.hasSummaryKey))
        }
        Button("Test") { Task { await model.testSummary() } }
          .disabled(model.summaryTest.isTesting)
          .macTooltip(Tooltips.testSummary(enabled: !model.summaryTest.isTesting))
        SummaryTestView(state: model.summaryTest)
      }
      if provider.takesKey {
        Text("The key is kept in the Keychain and never shown again.")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
    }
  }

  private var keyPrompt: String {
    if model.isSummaryKeyElsewhere { return "Enter the key for this endpoint" }
    if model.hasSummaryKey { return "Saved in the Keychain" }
    return switch provider {
    case .anthropic: "sk-ant-..."
    case .custom: "Optional"
    default: "API key"
    }
  }
}

private struct SummaryTestView: View {
  let state: SummaryTestState

  var body: some View {
    switch state {
    case .idle:
      EmptyView()
    case .testing:
      ProgressView().controlSize(.small)
    case .succeeded(let reply):
      StatusLabel(.good, reply).lineLimit(2)
    case .failed(let reason):
      StatusLabel(.bad, reason).lineLimit(3)
    }
  }
}
