import BasaltCore
import NtfyAppLogic
import NtfyCore
import SwiftUI

/// The result of a connection test, as the Server section and the onboarding show it.
struct ServerTestResultView: View {
  let state: ServerTestState

  @ViewBuilder private var droppedNote: some View {
    if let note = state.droppedTopicsNote {
      StatusLabel(.warn, note)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) { labels }
  }

  @ViewBuilder private var labels: some View {
    switch state {
    case .idle:
      EmptyView()
    case .testing:
      ProgressView("Testing the connection…")
        .controlSize(.small)
    case .finished(let result):
      StatusLabel(state.isSaved ? .good : .bad, result.explanation)
    case .savedWithout(let topics, _):
      StatusLabel(.good, ServerTestResult.ok(topics: topics).explanation)
      droppedNote
    case .savedPublic(let topics, _):
      StatusLabel(.good, "Connected and saved. Reading \(topics.joined(separator: ", ")).")
      droppedNote
    }
  }
}

struct SettingsServerSection: View {
  @Bindable var model: SettingsModel

  var body: some View {
    Form {
      Section("Connection") {
        LabeledContent("Status", value: model.app.connection.title)
        Picker("Sign-in", selection: $model.signIn) {
          Text("Sign in with a token").tag(ServerSignIn.token)
          Text("Public topics, no account").tag(ServerSignIn.publicTopics)
        }
        .pickerStyle(.segmented)
        .macTooltip(Tooltips.setting(.anonymous))
        switch model.signIn {
        case .token: tokenFields
        case .publicTopics: publicFields
        }
        HStack {
          Button("Test and save") { Task { await model.testAndSave() } }
            .disabled(model.serverTest.isTesting || address.isEmpty)
            .macTooltip(Tooltips.testAndSave(enabled: !address.isEmpty))
          ServerTestResultView(state: model.serverTest)
        }
        Text(note)
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      Section("Plain http") {
        Toggle(
          settingLabel(.allowInsecure),
          isOn: Binding(
            get: { model.config.allowInsecure },
            set: { value in Task { await model.setAllowInsecure(value) } })
        )
        .macTooltip(Tooltips.setting(.allowInsecure))
        StatusLabel(
          .warn,
          "Without https the token is sent unencrypted and anyone on the network path can read it. "
            + "Only turn this on for a server on a network you trust."
        )
      }
      Section {
        Toggle(
          settingLabel(.allowPrivateNetworkActions),
          isOn: Binding(
            get: { model.config.allowPrivateNetworkActions },
            set: { value in Task { await model.setAllowPrivateNetworkActions(value) } })
        )
        .macTooltip(Tooltips.setting(.allowPrivateNetworkActions))
      } header: {
        Text("Message buttons")
      } footer: {
        Text(
          "A message can carry buttons that send an http request. By default ntfy-mac asks before "
            + "a button reaches a device on your own network, such as your router. "
            + "Turn this on only if you trust every topic you subscribe to."
        )
      }
    }
    .formStyle(.grouped)
    .confirmationDialog("This removes your token.", isPresented: $model.confirmsTokenRemoval) {
      Button("Remove token", role: .destructive) { Task { await model.confirmTokenRemoval() } }
      Button("Cancel", role: .cancel) {}
    }
  }

  @ViewBuilder private var tokenFields: some View {
    TextField(settingLabel(.serverURL), text: $model.urlText, prompt: Text("ntfy.example.com"))
      .autocorrectionDisabled()
      .macTooltip(Tooltips.setting(.serverURL))
    SecureField(
      settingLabel(.token), text: $model.tokenText, prompt: Text(model.maskedTokenPlaceholder)
    )
    .macTooltip(Tooltips.setting(.token))
  }

  @ViewBuilder private var publicFields: some View {
    TextField(settingLabel(.serverURL), text: $model.publicURLText, prompt: Text("ntfy.sh"))
      .autocorrectionDisabled()
      .macTooltip(Tooltips.setting(.anonymous))
    TextField("Topic", text: $model.publicTopicText, prompt: Text("topic name"))
      .autocorrectionDisabled()
      .macTooltip(Tooltips.setting(.topicSubscribe))
  }

  private var address: String {
    model.signIn == .token ? model.urlText : model.publicURLText
  }

  private var note: String {
    switch model.signIn {
    case .token:
      "The token is kept in the Keychain and never shown again. "
        + "Leave it empty to keep the saved one for this server."
    case .publicTopics:
      "Anyone who knows the name can read it."
    }
  }
}
