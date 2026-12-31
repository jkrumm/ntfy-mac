import BasaltUI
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
        .help(settingCommandHint(.summaryEnabled))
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
        .help(settingCommandHint(.summaryEngine))
      } footer: {
        Text(
          "One line about the routine messages, marked ✦, when three or more kinds came. "
            + model.summaryEngineNote
        )
      }
      Section("Endpoint") {
        TextField(
          settingLabel(.summaryEndpoint), text: $model.summaryEndpointText,
          prompt: Text("https://api.anthropic.com")
        )
        .autocorrectionDisabled()
        .onSubmit { Task { await model.commitSummaryEndpoint() } }
        .help(settingCommandHint(.summaryEndpoint))
        SecureField(
          settingLabel(.summaryKey), text: $model.summaryKeyText,
          prompt: Text(keyPrompt)
        )
        .onSubmit { Task { await model.saveSummaryKey() } }
        .help(settingCommandHint(.summaryKey))
        TextField(settingLabel(.summaryModel), text: $model.summaryModelText)
          .autocorrectionDisabled()
          .onSubmit { Task { await model.commitSummaryModel() } }
          .help(settingCommandHint(.summaryModel))
        HStack {
          Button("Save") {
            Task {
              guard await model.commitSummaryEndpoint() else { return }
              await model.commitSummaryModel()
              await model.saveSummaryKey()
            }
          }
          Button("Remove key") { Task { await model.clearSummaryKey() } }
            .disabled(!model.hasSummaryKey)
          Button("Test") { Task { await model.testSummary() } }
            .disabled(model.summaryTest.isTesting)
          SummaryTestView(state: model.summaryTest)
        }
        Text(
          "The key is kept in the Keychain and never shown again. A gateway may take an alias "
            + "such as haiku as the model."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
      }
      Section("When") {
        Stepper(
          "\(settingLabel(.summaryMinAwayMinutes)): \(model.config.summary.minAwayMinutes)",
          value: Binding(
            get: { model.config.summary.minAwayMinutes },
            set: { value in Task { await model.setSummaryMinAwayMinutes(value) } }),
          in: 0...600, step: 5
        )
        .help(settingCommandHint(.summaryMinAwayMinutes))
      }
    }
    .formStyle(.grouped)
  }

  private var keyPrompt: String {
    if model.isSummaryKeyElsewhere { return "Enter the key for this endpoint" }
    return model.hasSummaryKey ? "Saved in the Keychain" : "sk-ant-..."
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
