#if SNAPSHOT_HARNESS
  import Foundation
  import NtfyCore

  /// Realistic messages for the snapshots, spread over several days and topics. Times are
  /// relative to `now`, so the day headers and relative times read as they would in use.
  enum SnapshotFixtures {
    static let longTopic = "kubernetes-production-cluster-deployments-eu-west"
    // A literal address that always parses.
    // swift-format-ignore: NeverForceUnwrap
    static let chartURL = URL(string: "https://ntfy.example.com/file/disk-usage.png")!

    struct Entry {
      let message: NtfyMessage
      let isRead: Bool
      let isAcknowledged: Bool
    }

    static func entries(now: Date) -> [Entry] {
      alerts(now: now) + ci(now: now) + home(now: now) + kubernetes(now: now)
    }

    /// The busy week: ten topics, one muted, a flood of unread deploys, a burst of builds within one
    /// minute, an outage that is still open, a question and the long names. `entries` stays as it is.
    static func busy(now: Date) -> [Entry] {
      outages(now: now) + question(now: now) + burst(now: now) + flood(now: now) + others(now: now)
    }

    /// The topics of the busy week; the deploys topic is muted in its settings.
    static let busyTopics = [
      "alerts", "decisions", "builds", "deploys", "backups", "garden", longBusyTopic, "weather",
      "lab", "printer",
    ]

    private static let longBusyTopic = "backup-verification-nightly-eu-west-cluster"
    private static let busyTitle =
      "Nightly restic check: one snapshot missing on backups-02, retention needs a look"

    /// The NAS is still down; the gateway went down and came back eleven minutes later.
    private static func outages(now: Date) -> [Entry] {
      func at(_ minutes: Double) -> Date { ago(minutes, from: now) }
      return [
        Entry(
          message: NtfyMessage(
            id: "nas-down", topic: "alerts", time: at(4), title: "nas-01 Down [Uptime-Kuma]",
            body: "HTTP check failed three times in a row.", priority: .high,
            tags: ["red_circle"]),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "gw-down", topic: "alerts", time: at(17), title: "gateway Down [Uptime-Kuma]",
            body: "HTTP check failed three times in a row.", priority: .high,
            tags: ["red_circle"]),
          isRead: true, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "gw-up", topic: "alerts", time: at(6), title: "gateway Up [Uptime-Kuma]",
            body: "Back after 11 minutes.", priority: .default, tags: ["green_circle"]),
          isRead: false, isAcknowledged: false),
      ]
    }

    /// A question with two answers, each an action that calls a URL.
    private static func question(now: Date) -> [Entry] {
      [
        Entry(
          message: NtfyMessage(
            id: "dec-1", topic: "decisions", time: ago(2, from: now), title: "Decision needed",
            body: "Restore test on Friday, or skip it this week?", priority: .high,
            tags: ["question"],
            actions: [
              MessageAction(
                kind: .http, label: "Plan A", url: URL(string: "https://example.com/decide/a")),
              MessageAction(
                kind: .http, label: "Plan B", url: URL(string: "https://example.com/decide/b")),
            ]),
          isRead: false, isAcknowledged: false)
      ]
    }

    /// Forty build results within one minute, eighteen minutes ago. Only the number differs.
    private static func burst(now: Date) -> [Entry] {
      (0..<40).map { (index: Int) -> Entry in
        Entry(
          message: NtfyMessage(
            id: "bld-\(index)", topic: "builds", time: ago(18 - Double(index) / 40, from: now),
            title: "Build passed", body: "main · build #\(4800 + index) · 214 tests",
            priority: .default, tags: ["white_check_mark"]),
          isRead: false, isAcknowledged: false)
      }
    }

    /// A thousand unread "Deployed" messages on the muted topic, from 30 minutes to 14 days ago.
    private static func flood(now: Date) -> [Entry] {
      (0..<1000).map { (index: Int) -> Entry in
        Entry(
          message: NtfyMessage(
            id: "dep-\(index)", topic: "deploys",
            time: ago(30 + (14 * day - 30) * Double(index) / 999, from: now),
            title: "Deployed", body: "payments-api is live", priority: .default, tags: ["rocket"]),
          isRead: false, isAcknowledged: false)
      }
    }

    /// The rest of the ten: a title of 80 characters, a message without a title, a long topic
    /// name and three topics with one message each.
    private static func others(now: Date) -> [Entry] {
      func at(_ minutes: Double) -> Date { ago(minutes, from: now) }
      return [
        Entry(
          message: NtfyMessage(
            id: "bkp-1", topic: "backups", time: at(10), title: busyTitle,
            body: "13 of 14 snapshots verified. Run the check again after the disk is replaced.",
            priority: .default, tags: ["floppy_disk"]),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "gar-1", topic: "garden", time: at(8), body: "Irrigation ran for six minutes.",
            priority: .default),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "lng-1", topic: longBusyTopic, time: at(60), title: "Verification finished",
            body: "eu-west: no errors.", priority: .low),
          isRead: true, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "wea-1", topic: "weather", time: at(61), title: "Rain from 18:00",
            body: "About 4 mm.", priority: .default, tags: ["cloud_with_rain"]),
          isRead: true, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "lab-1", topic: "lab", time: at(62), title: "Scrub finished",
            body: "pool tank: 0 errors", priority: .low),
          isRead: true, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "prn-1", topic: "printer", time: at(63), title: "Toner low",
            body: "Black cartridge at 12%.", priority: .default, tags: ["printer"]),
          isRead: true, isAcknowledged: false),
      ]
    }

    /// The minutes before `now`, as a date.
    private static func ago(_ minutes: Double, from now: Date) -> Date {
      now.addingTimeInterval(-minutes * 60)
    }

    private static let hour = 60.0
    private static let day = 24 * hour

    /// The urgent one, unacknowledged, with actions and an image, and older acknowledged ones.
    /// Four actions, more than a banner shows.
    private static var backupActions: [MessageAction] {
      func url(_ path: String) -> URL? { URL(string: "https://nas.example.com/\(path)") }
      return [
        MessageAction(kind: .view, label: "Open log", url: url("log")),
        MessageAction(kind: .http, label: "Unlock repository", url: url("api/unlock")),
        MessageAction(kind: .http, label: "Run backup again", url: url("api/backup")),
        MessageAction(kind: .broadcast, label: "Wake phone"),
      ]
    }

    private static func alerts(now: Date) -> [Entry] {
      func at(_ minutes: Double) -> Date { ago(minutes, from: now) }
      return [
        Entry(
          message: NtfyMessage(
            id: "al-1", topic: "alerts", time: at(4), title: "Disk almost full on nas-01",
            body: "Volume /mnt/tank is at 96% (4.1 TB of 4.3 TB). Snapshots older than 30 days "
              + "can be pruned.\nFree space drops about 12 GB per hour.",
            priority: .max, tags: ["rotating_light", "warning"],
            click: URL(string: "https://nas.example.com/volumes"),
            attachment: MessageAttachment(
              url: chartURL, name: "disk-usage.png", mimeType: "image/png", size: 48_213),
            actions: [
              MessageAction(
                kind: .view, label: "Open dashboard", url: URL(string: "https://nas.example.com")),
              MessageAction(
                kind: .http, label: "Prune snapshots",
                url: URL(string: "https://nas.example.com/api/prune")),
              MessageAction(kind: .copy, label: "Copy path", value: "/mnt/tank"),
            ]),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "al-2", topic: "alerts", time: at(25), title: "Backup job failed",
            body: "restic exited with code 1: repository is locked by another process.",
            priority: .high, tags: ["x"], actions: backupActions),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "al-3", topic: "alerts", time: at(day + 2 * hour),
            title: "Certificate expires in 7 days",
            body: "home.example.com renews automatically; no action needed unless it fails again.",
            priority: .high, tags: ["lock"]),
          isRead: true, isAcknowledged: true),
        Entry(
          message: NtfyMessage(
            id: "al-4", topic: "alerts", time: at(3 * day), title: "UPS on battery",
            body: "Power returned after 42 seconds.", priority: .max, tags: ["zap"]),
          isRead: true, isAcknowledged: true),
      ]
    }

    /// Normal, low and min with emoji tags.
    private static func ci(now: Date) -> [Entry] {
      func at(_ minutes: Double) -> Date { ago(minutes, from: now) }
      return [
        Entry(
          message: NtfyMessage(
            id: "ci-1", topic: "ci", time: at(11), title: "Build #4812 passed",
            body: "main · 214 tests · 3m 12s", priority: .default,
            tags: ["white_check_mark"], click: URL(string: "https://ci.example.com/runs/4812")),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "ci-2", topic: "ci", time: at(95), title: "Deploy to staging finished",
            body: "api@4f2c1ab is live on staging.example.com", priority: .default,
            tags: ["rocket"]),
          isRead: true, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "ci-3", topic: "ci", time: at(day + 5 * hour), title: "Nightly cache warm-up",
            body: "Finished in 18 minutes.", priority: .low, tags: ["hourglass"]),
          isRead: true, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "ci-4", topic: "ci", time: at(day + 6 * hour), body: "runner-3 heartbeat",
            priority: .min),
          isRead: true, isAcknowledged: false),
      ]
    }

    /// Normal, markdown and a very long title and body.
    private static func home(now: Date) -> [Entry] {
      func at(_ minutes: Double) -> Date { ago(minutes, from: now) }
      return [
        Entry(
          message: NtfyMessage(
            id: "ho-1", topic: "home", time: at(38), title: "Front door opened",
            body: "Opened at 09:14.", priority: .default, tags: ["door"]),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "ho-2", topic: "home", time: at(day + 90), title: "Washing machine done",
            body: "Cycle finished. Clothes are waiting.", priority: .low, tags: ["tada"]),
          isRead: true, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "ho-3", topic: "home", time: at(2 * day + hour), title: "Weekly home summary",
            body: markdown, priority: .default, tags: ["house"], contentType: "text/markdown"),
          isRead: true, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "ho-4", topic: "home", time: at(12 * day),
            title:
              "A rather long notification title that goes on for quite a while to see how it wraps",
            body:
              "The body is long as well. It describes in detail what happened, because some senders "
              + "put whole log excerpts into a notification, and the layout has to stay readable "
              + "when that happens. It keeps going for several lines on purpose.",
            priority: .default, tags: ["memo"]),
          isRead: true, isAcknowledged: false),
      ]
    }

    /// A topic with a very long name.
    private static func kubernetes(now: Date) -> [Entry] {
      func at(_ minutes: Double) -> Date { ago(minutes, from: now) }
      return [
        Entry(
          message: NtfyMessage(
            id: "k8-1", topic: longTopic, time: at(160), title: "Rollout complete",
            body: "payments-api 14/14 pods ready.", priority: .default, tags: ["ship"]),
          isRead: false, isAcknowledged: false),
        Entry(
          message: NtfyMessage(
            id: "k8-2", topic: longTopic, time: at(day + 40), title: "Autoscaler added 2 nodes",
            body: "Pending pods: 0", priority: .min),
          isRead: true, isAcknowledged: false),
      ]
    }
  }

  extension SnapshotFixtures {
    /// A question asked on this Mac two minutes ago, which still waits.
    static func asked(now: Date) -> Entry {
      let question = Question("Deploy v2 to production?", detail: "14 commits, tests green")
      return Entry(
        message: question.message(id: "ask-1", at: now.addingTimeInterval(-2 * 60)),
        isRead: false, isAcknowledged: false)
    }

    /// Open for three days, so the panel only counts it.
    static func forgotten(now: Date) -> Entry {
      Entry(
        message: NtfyMessage(
          id: "old-1", topic: "alerts", time: now.addingTimeInterval(-3 * 24 * 60 * 60),
          title: "Certificate renewal failed", body: "home.example.com expires soon.",
          priority: .high),
        isRead: false, isAcknowledged: false)
    }
  }

  extension SnapshotFixtures {
    private static let markdown = """
      ## Weekly summary

      - **3** doors opened after midnight
      - Heating ran for `4h 12m`
      - Next check: [dashboard](https://home.example.com/summary)

      > Everything looks normal.
      """
  }

  extension SnapshotFixtures {
    /// Every kind of block the message's text view draws.
    static func formatted(now: Date) -> Entry {
      Entry(
        message: NtfyMessage(
          id: "fmt-1", topic: "home", time: ago(20, from: now), title: "Backup report",
          body: """
            The nightly run **finished with a warning**. Everything else is *as usual*.

            ## What happened
            - 13 of 14 snapshots verified
            - one is missing on the second disk
            - ~~the retention job~~ ran late

            ## Next step
            Run the check again, then read [the notes](https://example.com/notes):

            ```
            restic check --read-data-subset=1/10
            restic snapshots --latest 5
            ```

            The disk has room for about 40 more nights.
            """,
          priority: .default, tags: ["floppy_disk"], contentType: "text/markdown"),
        isRead: true, isAcknowledged: false)
    }
  }
#endif
