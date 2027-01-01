#if SNAPSHOT_HARNESS
  import Foundation
  import NtfyCore

  extension SnapshotFixtures {
    /// The topics of the release pictures that the account does not already have.
    static let releaseTopics = ["backups"]

    /// What the pictures of a release show: few messages, every text short enough to be drawn
    /// whole, none twice.
    static func release(now: Date, asking: Bool) -> [Entry] {
      var new = releaseNew(now: now)
      // The question takes a row's room: two messages fewer, so the panel does not scroll.
      if asking { new.removeAll { ["ho-1", "bk-1"].contains($0.message.id) } }
      return releaseOpen(now: now) + new + releaseRead(now: now)
    }

    private static func releaseOpen(now: Date) -> [Entry] {
      func url(_ path: String) -> URL? { URL(string: "https://nas.example.com/\(path)") }
      return [
        Entry(
          message: NtfyMessage(
            id: "al-1", topic: "alerts", time: now.addingTimeInterval(-4 * 60),
            title: "Disk almost full on nas-01", body: "/mnt/tank is at 96%", priority: .max,
            tags: ["rotating_light"],
            actions: [
              MessageAction(kind: .view, label: "Dashboard", url: url("volumes")),
              MessageAction(kind: .http, label: "Prune", url: url("api/prune")),
              MessageAction(kind: .copy, label: "Copy path", value: "/mnt/tank"),
            ]),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "al-2", topic: "alerts", time: now.addingTimeInterval(-25 * 60),
            title: "Backup job failed", body: "The repository is locked.", priority: .high,
            actions: [
              MessageAction(kind: .view, label: "Open log", url: url("log")),
              MessageAction(kind: .http, label: "Unlock", url: url("api/unlock")),
              MessageAction(kind: .http, label: "Retry", url: url("api/backup")),
            ]),
          isRead: false, isAcknowledged: false),
      ]
    }

    private static func releaseNew(now: Date) -> [Entry] {
      func entry(
        _ id: String, _ topic: String, minutes: Double, title: String, body: String,
        priority: Priority = .default
      ) -> Entry {
        Entry(
          message: NtfyMessage(
            id: id, topic: topic, time: now.addingTimeInterval(-minutes * 60), title: title,
            body: body, priority: priority),
          isRead: false, isAcknowledged: false)
      }
      return [
        entry(
          "ci-1", "ci", minutes: 11, title: "Build #4812 passed", body: "main · 214 tests"),
        entry(
          "ho-1", "home", minutes: 38, title: "Front door opened", body: "Someone came in."),
        entry(
          "bk-1", "backups", minutes: 120, title: "Snapshot verified", body: "All files are intact."
        ),
        // Low priority: the panel does not list it, and so shows its count of the rest.
        entry(
          "ho-3", "home", minutes: 180, title: "Vacuum finished", body: "The floors are clean.",
          priority: .low),
      ]
    }

    private static func releaseRead(now: Date) -> [Entry] {
      func entry(
        _ id: String, _ topic: String, hours: Double, title: String, body: String
      ) -> Entry {
        Entry(
          message: NtfyMessage(
            id: id, topic: topic, time: now.addingTimeInterval(-hours * 60 * 60), title: title,
            body: body, priority: .low),
          isRead: true, isAcknowledged: true)
      }
      return [
        entry(
          "ci-2", "ci", hours: 26, title: "Deploy to staging finished",
          body: "The API is live on staging.example.com."),
        entry(
          "ho-2", "home", hours: 28, title: "Washing machine done",
          body: "The clothes are waiting."),
        entry(
          "al-3", "alerts", hours: 30, title: "Certificate renewed",
          body: "home.example.com is valid for 90 days."),
      ]
    }
  }
#endif
