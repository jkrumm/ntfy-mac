import AppKit
import NtfyAppLogic
import SwiftUI

/// The welcome window: two steps in one window. Closing it, by Later, Done or the close button,
/// dismisses the welcome for good (`WindowCoordinator` tells `OnboardingState`).
struct OnboardingWindow: View {
  @Bindable var model: OnboardingModel
  @Environment(\.dismiss) private var dismiss

  private static let activation = NotificationCenter.default.publisher(
    for: NSApplication.didBecomeActiveNotification)

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(model.step.title).font(.title2.bold())
      Group {
        switch model.step {
        case .connect: OnboardingConnectStep(model: model)
        case .see: OnboardingSeeStep(model: model)
        }
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
      Spacer(minLength: 0)
      footer
    }
    .padding(24)
    .frame(width: 520, height: 540)
    .onAppear {
      model.reset()
      model.follow()
    }
    .onDisappear { model.stop() }
    .onReceive(Self.activation) { _ in Task { await model.refreshPermission() } }
  }

  private var footer: some View {
    HStack {
      Text("Step \(model.step.rawValue + 1) of \(OnboardingModel.Step.allCases.count)")
        .font(.callout).foregroundStyle(.secondary)
      Spacer()
      switch model.step {
      case .connect:
        Button("Later") { dismiss() }
        Button("Connect") { Task { await model.connect() } }
          .keyboardShortcut(.defaultAction)
          .disabled(!model.canConnect)
      case .see:
        // Without a topic, Return belongs to Subscribe.
        Button("Done") {
          Task { if await model.finish() { dismiss() } }
        }
        .keyboardShortcut(model.topics.isEmpty ? nil : .defaultAction)
      }
    }
  }
}
