import NtfyAppLogic
import SwiftUI

/// What the front History window exports with; set by the window, read by the File menu.
struct HistoryExportAction {
  let run: (ExportFormat) -> Void
}

extension FocusedValues {
  @Entry var historyExport: HistoryExportAction?
}

/// File > Export: the messages matching the filters of the History window. Disabled while another
/// window is in front.
struct HistoryExportCommands: Commands {
  @FocusedValue(\.historyExport) private var export

  var body: some Commands {
    CommandGroup(replacing: .importExport) {
      Button("Export as JSON…") { export?.run(.json) }
        .disabled(export == nil)
      Button("Export as CSV…") { export?.run(.csv) }
        .disabled(export == nil)
    }
  }
}
