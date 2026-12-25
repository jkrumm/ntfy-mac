import Foundation
import NtfyCore
import NtfyPlatform
import NtfyStore

extension DoctorChecks {
  /// Names the config, not the database, when the file cannot say which server the rows belong to.
  func historyCheck() async -> DoctorCheck {
    let database = environment.paths.databaseURL
    guard FileManager.default.fileExists(atPath: database.path) else {
      return DoctorCheck("history", .warn, "No history database yet (created by the app)")
    }
    let server: String?
    do throws(NtfyError) {
      server = try await environment.historyServer()
    } catch {
      return .failure("history", error, "Config file unreadable, history not checked")
    }
    guard let server else {
      return DoctorCheck("history", .warn, "No server configured, history not checked")
    }
    do throws(NtfyError) {
      let store = try SQLiteHistoryStore.openReadOnly(
        at: database, server: server, clock: SystemClock())
      defer { try? store.close() }
      let last = try await store.lastMessageID()
      return DoctorCheck("history", .passed, "Readable, last message: \(last ?? "(none)")")
    } catch {
      return .failure("history", error, "History database unreadable")
    }
  }
}
