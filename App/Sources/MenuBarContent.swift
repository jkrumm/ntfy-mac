import AppKit
import BasaltCore
import NtfyAppLogic
import SwiftUI

/// The panel of the menu bar item (`.window` style, so it is live): a verdict, what is open or new,
/// and the rest as counts. Mouse and keys end in the same commands.
struct MenuBarContent: View {
  static let width = CGFloat(SnapshotPlan.popoverWidth)
  private static let maxHeight: CGFloat = 480

  let model: AppModel
  let windows: WindowRouter
  let coordinator: WindowCoordinator
  let updates: UpdateMenuModel
  /// What is chosen each time the panel opens: nothing, except in the UI snapshots.
  private let initialSelection: PanelSelection
  private let close: @MainActor () -> Void
  @State private var selection: PanelSelection
  @Environment(\.openWindow) private var openWindow

  init(
    model: AppModel, windows: WindowRouter, coordinator: WindowCoordinator,
    updates: UpdateMenuModel, initialSelection: PanelSelection = PanelSelection(),
    close: @escaping @MainActor () -> Void = PanelWindow.close
  ) {
    self.model = model
    self.windows = windows
    self.coordinator = coordinator
    self.updates = updates
    self.initialSelection = initialSelection
    self.close = close
    _selection = State(initialValue: initialSelection)
  }

  var body: some View {
    // The ages move on while the panel stays open.
    TimelineView(.everyMinute) { _ in
      let now = Date()
      let content = model.panel
      PanelHeight(max: Self.maxHeight) {
        VStack(alignment: .leading, spacing: 0) {
          MenuPanelHeader(
            model: model, updates: updates, now: now, selection: $selection,
            choose: { option in
              selection.closeMenu()
              perform(.choose(option))
            },
            canClear: content?.canClear(at: now) ?? false, perform: perform)
          MenuPanelNotices(model: model, updates: updates, windows: windows, close: close)
          Divider().padding(.horizontal, 14)
          if let content {
            ViewThatFits(in: .vertical) {
              list(content, now: now)
              scrolling(content, now: now)
            }
            Divider().padding(.horizontal, 14)
          }
          footer
        }
        .frame(width: Self.width)
      }
    }
    .task { coordinator.install(openWindow) }
    .onChange(of: windows.request) { coordinator.fulfil(windows) }
    .onChange(of: model.panel?.rows.map(\.id) ?? []) { _, rows in selection.keep(rows) }
    .onPanelKey(press)
    .onOwnWindowKey {
      selection = initialSelection
      Task {
        await model.refreshPermission()
        await model.menuOpened()
      }
    }
  }

  // MARK: List

  private func scrolling(_ content: PanelContent, now: Date) -> some View {
    ScrollViewReader { proxy in
      ScrollView { list(content, now: now) }
        .onChange(of: selection.row) { _, row in
          if let row { proxy.scrollTo(row) }
        }
    }
  }

  private func list(_ content: PanelContent, now: Date) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if !content.open.isEmpty {
        heading("Open")
        rows(content.open, now: now)
      }
      if !content.fresh.isEmpty {
        heading("New since \(model.clockText(content.since))")
        rows(content.fresh, now: now)
      }
      if content.rows.isEmpty { heading("Since \(model.clockText(content.since))") }
      counts(content)
    }
  }

  private func heading(_ text: String) -> some View {
    Text(verbatim: text)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(.secondary)
      .accessibilityAddTraits(.isHeader)
      .padding(.horizontal, 14)
      .padding(.top, 10)
      .padding(.bottom, 2)
  }

  private func rows(_ rows: [PanelRow], now: Date) -> some View {
    ForEach(rows) { row in
      MenuPanelRow(
        row: row, now: now, chosen: selection.row == row.id,
        numbered: selection.takesNumbers(row.id),
        open: { perform(.open(row.id)) }, done: { perform(.done(row.id)) },
        press: { button in
          let ids = model.panel?.rows.map(\.id) ?? []
          perform(selection.take(button, of: row.id, rows: ids))
        })
    }
  }

  private func counts(_ content: PanelContent) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      ForEach(content.lines) { line in
        count(line.text, symbol: symbol(line.kind))
      }
      if content.rows.isEmpty, content.lines.isEmpty { count("No messages", symbol: "tray") }
    }
    .padding(.horizontal, 14)
    .padding(.top, 6)
    .padding(.bottom, 10)
  }

  private func count(_ text: String, symbol: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: symbol)
        .font(.system(size: 12))
        .frame(width: 18)
        .accessibilityHidden(true)
      Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
    }
    .font(.callout)
    .foregroundStyle(.secondary)
  }

  private func symbol(_ kind: PanelLine.Kind) -> String {
    switch kind {
    case .moreOpen: "ellipsis.circle"
    case .older: "clock"
    case .recovered: "checkmark.circle"
    case .topics: "tray"
    }
  }

  // MARK: Footer

  private var footer: some View {
    HStack(spacing: 14) {
      if let row = selection.row {
        command("Open", key: "↩") { perform(.open(row)) }
          .macTooltip(Tooltips.openRow)
        command("Done", key: "⌘D") { press(.done) }
          .macTooltip(Tooltips.done)
      }
      Spacer()
      command("History", key: "⌘Y") { perform(.history) }
        .macTooltip(Tooltips.openHistory)
    }
    .padding(.horizontal, 14)
    .frame(height: 36)
  }

  private func command(_ title: String, key: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Text(title)
        Text(key).foregroundStyle(.secondary).accessibilityHidden(true)
      }
      .font(.callout)
      .frame(minHeight: 24)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  // MARK: Commands

  private func press(_ key: PanelKey) {
    let listed = model.panel?.rows ?? []
    let now = Date()
    let command = selection.press(
      key, rows: listed.map(\.id),
      buttons: Dictionary(uniqueKeysWithValues: listed.map { ($0.id, $0.buttons(at: now)) }),
      updates: updates.canCheck)
    if let command {
      perform(command)
    }
  }

  private func perform(_ command: PanelSelection.Command) {
    switch command {
    case .open(let id): open(id)
    case .done(let id):
      guard let row = row(id) else { return }
      Task { await model.done(row.group) }
    case .clear: Task { await model.clear() }
    case .readAll: Task { await model.readAll() }
    case .history:
      close()
      coordinator.show(.history)
    case .choose(let option): choose(option)
    case .press(let button): Task { await model.run(button) }
    case .close: close()
    }
  }

  private func open(_ id: String) {
    guard let row = row(id) else { return }
    close()
    windows.showHistory(selecting: row.newest)
    Task { await model.markRead(row.group) }
  }

  private func choose(_ option: PanelOption) {
    switch option {
    case .hour: Task { await model.pause(.duration(60 * 60)) }
    case .untilMorning: Task { await model.pause(.untilMorning) }
    case .untilResume: Task { await model.pause(.indefinitely) }
    case .presenting: Task { await model.setPresenting(true) }
    case .settings:
      close()
      coordinator.show(.settings)
    case .updates:
      close()
      updates.check()
    case .quit:
      close()
      NSApp.terminate(nil)
    }
  }

  private func row(_ id: String) -> PanelRow? { model.panel?.rows.first { $0.id == id } }
}
