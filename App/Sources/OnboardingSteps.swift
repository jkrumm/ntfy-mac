import AppKit
import BasaltCore
import NtfyAppLogic
import SwiftUI

struct OnboardingConnectStep: View {
  @Bindable var model: OnboardingModel
  @FocusState private var focus: Field?

  private enum Field { case url }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("ntfy-mac reads from an ntfy server: with your account, or a public topic without one.")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Picker("Sign-in", selection: $model.signIn) {
        Text("Sign in with a token").tag(ServerSignIn.token)
        Text("Public topics, no account").tag(ServerSignIn.publicTopics)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      switch model.signIn {
      case .token:
        TextField("Server URL", text: $model.urlText, prompt: Text("ntfy.example.com"))
          .autocorrectionDisabled()
          .focused($focus, equals: .url)
        SecureField("Access token", text: $model.tokenText, prompt: Text("tk_..."))
        note("The token stays in the Keychain.")
      case .publicTopics:
        TextField("Server URL", text: $model.publicURLText, prompt: Text("ntfy.sh"))
          .autocorrectionDisabled()
          .focused($focus, equals: .url)
        TextField("Topic", text: $model.publicTopicText, prompt: Text("topic name"))
          .autocorrectionDisabled()
        note("Anyone who knows the name can read it.")
      }
      ServerTestResultView(state: model.serverTest)
    }
    .defaultFocus($focus, .url)
    .confirmationDialog("This removes your token.", isPresented: $model.confirmsTokenRemoval) {
      Button("Remove token", role: .destructive) { Task { await model.confirmTokenRemoval() } }
      Button("Cancel", role: .cancel) {}
    }
  }

  private func note(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(.secondary)
  }
}

struct OnboardingSeeStep: View {
  @Bindable var model: OnboardingModel
  @FocusState private var focus: Field?

  private enum Field { case topic, newTopic }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      PermissionStatusView(flow: model.permission)
      Divider()
      if let note = model.serverTest.droppedTopicsNote {
        StatusLabel(.warn, note)
      }
      if model.topics.isEmpty {
        newTopic
      } else {
        send
      }
      if let error = model.topicError {
        StatusLabel(.bad, error)
      }
      Divider()
      Toggle("Open at login", isOn: $model.launchAtLogin)
      if let error = model.loginError {
        StatusLabel(.bad, error)
      }
    }
    .defaultFocus($focus, model.topics.isEmpty ? .newTopic : .topic)
  }

  private var newTopic: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("No topic yet. Name one to subscribe to it.")
        .foregroundStyle(.secondary)
      HStack {
        TextField("Topic", text: $model.newTopicText, prompt: Text("topic name"))
          .autocorrectionDisabled()
          .focused($focus, equals: .newTopic)
        Button("Subscribe") { Task { await model.subscribeTopic() } }
          .keyboardShortcut(.defaultAction)
          .macTooltip(Tooltips.subscribe)
      }
    }
  }

  private var send: some View {
    VStack(alignment: .leading, spacing: 8) {
      Picker("Topic", selection: $model.selectedTopic) {
        ForEach(model.topics, id: \.self) { Text($0).tag(String?.some($0)) }
      }
      .fixedSize()
      .focused($focus, equals: .topic)
      HStack {
        Button("Send a message") { Task { await model.send() } }
          .disabled(!model.canSend)
          .macTooltip(Tooltips.sendTest(enabled: model.canSend))
        arrival
      }
      if let topic = model.selectedTopic {
        Text("Everyone who follows \(topic) gets it.")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      if let command = model.curlCommand {
        HStack(alignment: .firstTextBaseline) {
          Text(command)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 8)
          Button("Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
          }
          .macTooltip(Tooltips.copyCommand)
        }
      }
    }
  }

  @ViewBuilder private var arrival: some View {
    if let text = model.arrivalText {
      switch model.arrival {
      case .arrived: StatusLabel(.good, text)
      case .nothingYet: StatusLabel(.warn, text)
      case .refused, .failed: StatusLabel(.bad, text)
      case .idle, .sending, .waiting: Text(text).foregroundStyle(.secondary)
      }
    }
  }
}
