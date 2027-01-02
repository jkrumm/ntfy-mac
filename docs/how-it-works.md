# How it works

One app holds the connection and the history. The CLI is a second front end over the same core. This page covers the moving parts; the code layout is in `docs/layout.md`.

## App and CLI

`NtfyMac.app` is a menu bar app with no Dock icon. It is the only long-lived process: it holds the stream, posts notifications and writes the history. Quitting ntfy-mac from the menu or with Cmd-Q asks first, because no alert arrives while it is quit; choosing "Pause until 8:00" instead keeps it open and shows held alerts after the pause. Logout, restart, shutdown and updates quit without asking. The `ntfy-mac` CLI lives inside the bundle at `NtfyMac.app/Contents/MacOS/ntfy-mac`; Homebrew and `install.sh` link it onto your PATH. The CLI never holds a connection.

- **Reads** (`ls`, `search`, `read`, `tail`, `wait`, `status`) go straight to the config and the history database, which is SQLite in WAL mode, so they work while the app is down. `tail --follow` and `wait` poll the database every 500 ms; `wait` starts the app first, because only the app fills the database.
- **Writes to state** (`config`, `subscribe`, `pause`, `resume`) edit the config file. The app watches it and applies the change, so it need not be reachable. `pause` stores `pausedUntil`; with no flags that is 2100-01-01 until `resume`. Held-back messages are stored and shown when the pause ends.
- **Read marks:** `read` marks a message read by writing to the history database itself (`--no-mark` skips it). Acknowledging goes through the app, because it has to withdraw the notification and stop the re-alerts.
- **App-only actions** (`ack`, `remind`, `delete`, `notify`, `login-item`, and the live state in `status` and `doctor`) go over a Unix domain socket in the app support directory, NDJSON. The CLI starts the app through LaunchServices when the command needs it and it is down.
- **Contract:** every command, flag, exit code and error code is in the generated [CLI reference](cli.md).

## Streaming

The app connects to `/<topics>/json` and reads the NDJSON stream with `URLSession`. A reconnect state machine with an injectable clock drives it:

- **Backoff** doubles from a short first delay up to 5 minutes, scaled by jitter into 50 to 100 percent. It resets only after a connection stayed up for 60 seconds, so a server that accepts and drops does not reset it.
- **Watchdog.** If nothing arrives (message or keepalive) for twice the observed keepalive gap, bounded to between 90 and 900 seconds, the connection counts as stalled and is replaced.
- **Terminal answers.** A 401 or 403, or a redirect, stops the stream: the token is never sent to another host. A plain http server address with a token stops it too, unless the host is loopback or `allowInsecure` is set. A 429 waits long. A stream that stays stopped for two minutes posts one notification, "ntfy-mac stopped receiving", with the reason; the next one comes only after it was connected again. A pause, quiet hours or a meeting holds it back until they end.
- **Wake and network changes.** Unless the stream has halted (see Terminal answers above), the app reconnects at once when your Mac wakes with a network path up, even if the connection is up, and when the network returns after being offline while the Mac is awake, without waiting for the watchdog or a backoff. A display wake reconnects only when no connection is up: paused, backing off, or waiting for topics. A change of network interface that stays online, such as Wi-Fi to Ethernet, triggers nothing in the app. If that change breaks a connection, the app retries on the usual backoff.
- **Offline and asleep.** While there is no network path, or the Mac is going to sleep, the app waits instead of counting failures. Neither wait depends on one event: after 60 seconds a connection is tried anyway, because the wake event of a Mac that wakes for seconds at a time (lid closed, a USB device or maintenance waking it every minute) can arrive late, out of order or not at all. A failed probe backs off like any other failure, and the network coming back still connects at once while the Mac is awake, unless the stream has halted (see Terminal answers above).

After every reconnect a poll request fetches what arrived during the gap. The cursor (`lastMessageId`, in `~/.local/share/ntfy-mac/state.json`) advances only after a message is stored.

## History and deduplication

Every message goes into the history database (GRDB over SQLite, WAL mode, mode 600) before it is shown; one that cannot be stored is shown all the same (see below). The key is `(server, topic, id)` and the insert ignores duplicates, so a replay after a reconnect, or a poll that overlaps the stream, creates no second row or notification. FTS5 powers search. Retention is per topic and pruning runs on a timer, not only at launch.

**When the history fails.** If ntfy-mac cannot write or open its history database, alerts still appear where possible, and it says when it cannot receive. A message that cannot be stored (full disk, for example) is shown once; the cursor stays, and the app reconnects and refetches from it with its usual backoff, so new messages arrive up to 5 minutes late. It remembers the last 500 messages shown or queued, in memory only, so one stored later can notify again only after a restart. If the database cannot be opened at all, nothing arrives: the menu bar shows a warning triangle and the History window gives the reason. Retries slow to every 5 minutes, and after two minutes it posts "ntfy-mac stopped receiving".

`message_delete` and `message_clear` events withdraw the stored message and its notification, also when they arrived during a connection gap: the poll after it applies them in order. A message with a `sequence_id` replaces the earlier one.

## Notifications

Delivery goes through one paced queue: sends are at least 1.5 seconds apart so macOS does not drop banners in a burst, higher priorities drain first, and failed posts are retried. The app posts through `UNUserNotificationCenter` as `com.jkrumm.ntfy-mac`; permission is per bundle id.

### Field mapping

| ntfy field   | macOS notification                                         |
| ------------ | ---------------------------------------------------------- |
| `title`      | Title. Falls back to the topic name                        |
| `message`    | Body                                                       |
| `topic`      | Subtitle (with emoji tags if present), thread grouping     |
| `priority`   | Sound, interruption level, relevance score, auto-dismiss   |
| `tags`       | Emoji in the subtitle (`warning` is a warning sign)        |
| `click`      | URL opened on click, limited to allowed schemes            |
| `attachment` | Inline image for `image/*`; other types in the History window |
| `icon`       | Thumbnail                                                  |
| `actions`    | Buttons for `view`, `http` and `copy`, plus Acknowledge           |

Icons and attachments are fetched with a size cap, without redirects, and the token is sent only to the server's own origin.

### Priority behavior

| Priority    | Sound | Interruption   | Auto-dismiss | Relevance |
| ----------- | ----- | -------------- | ------------ | --------- |
| 5 (urgent)  | Ping  | time-sensitive | never        | 1.0       |
| 4 (high)    | Ping  | time-sensitive | never        | 0.75      |
| 3 (default) | Pop   | active         | 8 s          | 0.5       |
| 2 (low)     | Tink  | active         | 5 s          | 0.25      |
| 1 (min)     | Tink  | active         | 4 s          | 0.0       |

A notification of priority 3 or higher stays when its dismiss time runs out while the display is dark, and gets its full dismiss time again when the display wakes. Priorities 1 and 2 are dismissed on time, dark display or not.

The time-sensitive level needs a restricted entitlement (`com.apple.developer.usernotifications.time-sensitive`, which needs a provisioning profile; a Developer ID release embeds it). The app reads its own entitlements at run time: with it, priorities 4 and 5 use the time-sensitive level; without it (an ad-hoc build) they degrade to the active level, so they are loud but may not break through every Focus. Sounds and dismiss times are configurable (`ntfy-mac config`). Urgent and high notifications repeat until acknowledged when `reAlert` is on.

### Re-alerts and being away

A banner posted while the displays are dark is never seen, and a re-alert every few minutes would use up its repeats on an empty room. While the displays are asleep (idle, lid closed or system sleep) the app holds each re-alert that comes due. When they wake, every unacknowledged message at or above the re-alert threshold that was posted or came due while you were away is posted again at once, with a full repeat budget. Acknowledging while away, or turning `reAlert` off, cancels it. Messages below the threshold are not posted again; they wait in Notification Center.

The system log keeps one line per such step (`delivery: away`, `back`, `re-alert held`, `posted priority N`) and per stream state change (`stream: paused -> connecting on didWake`), without message text, topic or error details: `log show --last 1h --predicate 'subsystem == "com.jkrumm.ntfy-mac"'`.

### Missed messages

Messages that must be acknowledged (priority at or above `reAlertMinPriority`, with `reAlert` on) and younger than 24 hours are always shown one by one, whatever else came in with them; they also start their re-alerts. When the app reconnects after a gap, it sorts the rest of the batch by the age of its oldest message:

| Age of oldest missed message | Behavior                                              |
| ---------------------------- | ----------------------------------------------------- |
| under 1 hour                 | Each message gets its own notification                |
| 1 to 12 hours                | One summary: "N notifications while you were away"    |
| over 12 hours                | Stored only, no notification                          |

## Away digest

The away digest is a single notification when you come back after `summary.minAwayMinutes` (default 60, at most 10080, a week), posted only when something open has a message since the last digest or your last look at the menu bar panel or History, whichever is later. A look while disconnected does not count. Otherwise the panel says once how many messages came and that nothing new needs you. It is off by default (`summary.enabled`), and its facts come from the history alone. A locked Mac counts as back when you unlock it, an unlocked one when its displays wake. A click on the digest opens History on the messages it was made from, and "Show all" brings the rest back. While the digest covers an absence, you get no "N notifications while you were away" summary. A pause, quiet hours or a meeting holds the digest back, and its time span rolls into the next one.

When three or more kinds of routine message came, the digest can end with one more line about them, marked ✦. `summary.engine` decides who writes it. `auto`, the default, asks your endpoint when its address and, where the provider needs one, its key are set, else the model of this Mac (macOS 26 with Apple Intelligence on). `device` asks only this Mac: it is free and nothing leaves it. `endpoint` asks only the endpoint, which gets the titles and texts of those messages. `counts` asks nobody. Pick the provider in Settings or with `ntfy-mac config set summary.provider <name>`: OpenAI, Gemini, Anthropic (the default), Ollama, LM Studio or any other address that speaks the OpenAI chat completions API. Ollama and LM Studio need no key and are never sent one. The line is dropped when it is longer than 160 characters or more than one line, has a web address, or names a number that is not in the messages. Without a line after 20 seconds the digest comes with the facts alone. What is open is never written by a model.

## Health record

The app keeps a small record of itself in `health.json` on your Mac, holding only numbers and times, and never sends it anywhere.

- **Runs:** when the app started and was last alive, when and how it ended (quit, system, update or unknown), its version, and how long the first connection took.
- **Days:** minutes connected, dropped connections by cause (sleep, network, server), messages received, how many came more than 10 seconds late while the Mac was awake and the longest such delay, CPU time and peak memory of the running app.
- **Last gap:** from when to when the app last received nothing for more than an hour, and how many messages the catch-up stored.
- **Looks:** how often the menu bar panel was opened each day, and when you last looked at it or at the History window. The bell and `ntfy-mac glance` count what is new from there.
- **Last digest:** when the away digest was last posted, or the return was calm.

The file sits beside the history database in the app support directory (mode 600), never holds a topic, title, message text, server or message id, keeps 90 days, and is removed by `ntfy-mac uninstall`. It is written at the start and end of a run, when the connection changes and with the hourly pruning, so counts of a crashed run can lack up to an hour. A file that does not decode is renamed to `health.json.broken`, and one written by a newer version is left as it is.

`ntfy-mac doctor` and `ntfy-mac status --json` read this record, so you or your agent can ask whether the app was off, how late messages came and what it cost. `doctor` checks `uptime`, `delay` and `cost` over the last 7 days; these only warn and never change the exit code. `status --json` reports `health`: state (`ok`, `none` or `unreadable`), last run and 7-day sums. The CLI only reads the file.

## Gap notice

After more than an hour without receiving, ntfy-mac says so once, with a silent notification: "ntfy-mac was off" (no sound, no banner), sent a minute after reconnecting. It gives the hours, start and end, and messages caught up. Above 12 hours, it adds that older ones may be gone from the server.

The gap runs from the end of the last run that had connected to this run's first connection (the threshold is 2 hours after a crash or kill), or from a dropped connection to the next, counting only time awake. Sleep alone never counts, and a never-connected Mac reports nothing. If the away digest is posted within that minute, the sentence becomes its first line, with no separate notification. A digest that cannot be posted hands the sentence back, and it follows as its own notification a minute later. During a pause, quiet hours or a meeting, nothing is posted. `health.json` keeps the gap, and `ntfy-mac glance --json` reports it as `gap` if it ended inside the requested window.

## Actions and attachments

- Click URLs and `view` buttons open only http, https and mailto; images are fetched only over http and https.
- An `http` action asks for confirmation when its target is not http(s), and, unless `allowPrivateNetworkActions` is on, for private-network targets (loopback, RFC 1918, CGNAT/tailnet, ULA, local names). It also asks when the target is your configured ntfy server (same scheme, host and port) under a name that resolves to a private address; every other name that resolves to a private address, or does not resolve, is refused. The host is resolved again before connecting; a DNS rebind between check and connect is a known residual.
- A sender's `copy` button, in the notification, menu bar panel and History, puts its `value` on your clipboard as unchanged plain text. The clipboard is written only when you press that button, by click or with its number key in the menu bar panel, and it acknowledges the message only if the sender set `clear`. A `copy` action without a value gets no button.
- History shows all of a sender's buttons, including those a notification has no room for, and asks the same confirmation questions as the notification. In History, a `view` button acknowledges the message only when the sender set `clear`.
- Images: same-origin credentials only, no redirects, 10 MB cap, 10 s and 15 s timeouts, JPEG, PNG or GIF by magic bytes; private hosts only when they are the server's own origin. The ntfy token is never sent to an action target.

## Topics

The app asks `/v1/account` for the topics you subscribe to and re-checks every 30 minutes. `NTFY_TOPICS` or `ntfy-mac subscribe` adds local ones. Without an account only the local ones are read. Muted topics are stored, never notify and stay out of All messages; a per-topic minimum priority holds quieter messages back.

## Credentials

The server URL lives in `~/.config/ntfy-mac/config.json`. The token lives in the Keychain (service `com.jkrumm.ntfy-mac`). `NTFY_URL` and `NTFY_TOKEN` serve as fallbacks when nothing is configured.

ntfy-mac sends your access token only to the server it was saved for. The token is saved together with that server, and moving from `http` to `https` on the same host counts as the same server. If the URL changes to another server, in the config file or through `NTFY_URL`, ntfy-mac stops receiving and asks for that server's token. Run `ntfy-mac setup` or enter the token in Settings. A token saved by an earlier version takes the URL configured at its first use. A topic name works like a password, so the topics you added for one server do not follow: setup to another server, in the terminal or in Settings, drops them and names them. `--keep-topics` takes them along. A URL changed by hand in the config file keeps them.

ntfy-mac can read public topics without an account, if you choose to. `ntfy-mac setup --anonymous` connects without a token and writes `anonymous: true` to the config; a missing token alone leaves the app not configured. A token always wins over that key, so setup refuses while one is stored (`--forget-token` deletes it) and always refuses with `NTFY_TOKEN` set. A rejected token stops the stream, with no anonymous retry. Without a token `publish` sends no credentials, `subscribe` lists only the typed topics and `doctor` reads each of them once. In a terminal, `ntfy-mac setup` offers this when you leave the token empty and none is stored.

## First run after 1.x

On launch the app checks for 1.x leftovers and removes them: the `com.jkrumm.ntfy-mac` LaunchAgent, the `homebrew.mxcl.ntfy-mac` service, the running daemon, `ntfy-notify.app` and its Launch Services entries, the old binary and logs. `config.json` and `state.json` stay. A plaintext token in `config.json` moves to the Keychain. `ntfy-mac migrate` does the same by hand; `--dry-run` lists what it would remove.

## Updates

Release assets are `ntfy-mac-<version>-arm64.tar.gz` (install.sh), `NtfyMac-<version>.zip` (Sparkle and the Homebrew cask) and `appcast.xml` (Sparkle) and `SHA256SUMS`. The app is Developer ID signed, notarized and stapled; `install.sh` checks the SHA-256 and that signature state before it touches an existing install.

A direct copy, and the Homebrew cask copy, update through Sparkle inside the app. The cask declares `auto_updates true`, yet on Homebrew 7.0.13 a bare `brew upgrade` still moves a cask copy whose app is older than the tap; it skips one that is already at the tap's version, whoever put it there. `ntfy-mac update` asks the running app over the socket: `--check` looks without a window, otherwise the app opens Sparkle's prompt. Sparkle accepts an update only with a valid EdDSA signature or the same code-signing identity, and refuses downgrades. It has no Team ID pin, so the app records the Team ID of its first Developer-ID-signed run (`team-pin` in the app support directory) and turns the updater off for a build signed by another team. A record that exists but cannot be read is left as it is, and a record that cannot be read or saved turns the updater off for that run. An ad-hoc development build and `NTFY_MAC_NO_SELF_UPDATE=1` leave the updater off; `ntfy-mac doctor` shows which.
