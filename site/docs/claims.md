# Claims

Each sentence of the page (`src/words.ts`) and the words in this repo that prove it. `make site-check` fails when a sentence has no row, a row has no sentence, or the source no longer says so.

| Claim | Source | Words there |
|-|-|-|
| ntfy-mac is an ntfy client that stays connected in the background of your Mac, shows alerts in the menu bar and works from the terminal. | docs/how-it-works.md | It is the only long-lived process: it holds the stream |
| ntfy-mac is an ntfy client that stays connected in the background of your Mac, shows alerts in the menu bar and works from the terminal. | docs/how-it-works.md | The CLI is a second front end over the same core. |
| It runs in the background, reconnects when your Mac wakes or comes back online, and fetches what it missed. | docs/how-it-works.md | the app reconnects at once when your Mac wakes with a network path up |
| It runs in the background, reconnects when your Mac wakes or comes back online, and fetches what it missed. | docs/how-it-works.md | when the network returns after being offline while the Mac is awake |
| It runs in the background, reconnects when your Mac wakes or comes back online, and fetches what it missed. | docs/how-it-works.md | After every reconnect a poll request fetches what arrived during the gap. |
| You see it in the menu bar, and your scripts and agents work with the same app from the terminal. | docs/how-it-works.md | The CLI is a second front end over the same core. |
| When the Mac or its display wakes, or the network comes back, a lost connection is retried at once. | docs/how-it-works.md | A display wake reconnects only when no connection is up |
| When the Mac or its display wakes, or the network comes back, a lost connection is retried at once. | docs/how-it-works.md | when the network returns after being offline while the Mac is awake |
| A connection that stops sending keepalives is replaced. | docs/how-it-works.md | the connection counts as stalled and is replaced |
| What arrived meanwhile is fetched, each message once, as long as the server still keeps it. | docs/how-it-works.md | creates no second row or notification |
| What arrived meanwhile is fetched, each message once, as long as the server still keeps it. | docs/how-it-works.md | older ones may be gone from the server |
| You get a notification when a rejected token stops it, and a note after a gap of more than an hour. | docs/how-it-works.md | A 401 or 403, or a redirect, stops the stream |
| You get a notification when a rejected token stops it, and a note after a gap of more than an hour. | docs/how-it-works.md | posts one notification, "ntfy-mac stopped receiving" |
| You get a notification when a rejected token stops it, and a note after a gap of more than an hour. | docs/how-it-works.md | After more than an hour without receiving, ntfy-mac says so once |
| Every setting of the app has a command. | docs/settings.md | Every setting the app's Settings window shows has a command. |
| Alerts carry the buttons their sender gave them. | docs/how-it-works.md | Buttons for `view`, `http` and `copy` |
| A script can ask you a question and wait for the answer. | docs/cli.md | shows the question as a notification with a button per option and prints the option that was pressed |
| An urgent alert repeats until you press Done, up to twelve times. | docs/how-it-works.md | notifications repeat until acknowledged when `reAlert` is on |
| An urgent alert repeats until you press Done, up to twelve times. | Sources/NtfyCore/Config.swift | reAlertMaxRepeats = 12 |
| Urgent and high alerts are time-sensitive, so a Focus can let them through. | docs/how-it-works.md | with it, priorities 4 and 5 use the time-sensitive level |
| Quiet hours and meetings can hold alerts back. | docs/how-it-works.md | A pause, quiet hours or a meeting |
| Each topic can be muted or given a minimum priority. | docs/how-it-works.md | a per-topic minimum priority holds quieter messages back |
| History is searchable and goes back 90 days. | docs/how-it-works.md | FTS5 powers search. |
| History is searchable and goes back 90 days. | Sources/NtfyCore/History.swift | maxAge: TimeInterval = 90 * 24 * 60 * 60 |
| An optional away digest can be summed up by your Mac's own model or an endpoint you choose. | docs/how-it-works.md | It is off by default (`summary.enabled`) |
| An optional away digest can be summed up by your Mac's own model or an endpoint you choose. | docs/how-it-works.md | else the model of this Mac |
| Shortcuts actions can pause, resume and clear alerts, or send a message. | docs/usage.md | ntfy-mac offers four actions, with no setup, to the Shortcuts app |
| Your access token is kept in the Keychain. | docs/how-it-works.md | The token lives in the Keychain |
| Free, MIT. macOS 15, Apple Silicon. | docs/install.md | Requires an Apple Silicon Mac on macOS 15 or later |
| Free, MIT. macOS 15, Apple Silicon. | LICENSE | MIT License |
| This request made the first row of the panel above. | docs/how-it-works.md | Buttons for `view`, `http` and `copy` |
| The row stays open until you press Done, and a repeat joins it. | docs/usage.md | Open ones stay until done. |
| The row stays open until you press Done, and a repeat joins it. | docs/usage.md | Repeats share a row |
| The command waits for you, then prints the button you pressed. | docs/cli.md | Ask a question and print the answer. |
| Put it in front of any step that needs your word. | docs/cli.md | For scripts and agents that need a decision from the user of this Mac. |
| Without an answer it gives up after five minutes with exit code 1. | docs/cli.md | Give up after this many seconds (default 300, at most 86400). |
| Without an answer it gives up after five minutes with exit code 1. | docs/cli.md | No answer within --timeout seconds exits 1 |
| Messages stay on your Mac for 90 days, up to 1,000 per topic. | Sources/NtfyCore/History.swift | init(maxPerTopic: Int = 1000, maxAge: TimeInterval = 90 * 24 * 60 * 60) |
| Hold alerts back overnight and let urgent ones through. | docs/settings.md | Urgent messages bypass quiet hours |
| Show one on this Mac, without a server. | docs/cli.md | Send a local notification through the app (no server needed). |
| Block a script until a matching message arrives. | docs/usage.md | `wait` blocks until a message on the topic matches |
| Follow a topic as one JSON object per line. | docs/usage.md | `tail` always prints NDJSON, oldest first. |
| Every command can print JSON, and exit codes are stable. | README.md | Every command takes `--json`, and exit codes are stable |
| Works with ntfy.sh or your own server. | docs/cli.md | ntfy-mac setup --anonymous --url https://ntfy.sh --topic builds |
| Works with ntfy.sh or your own server. | docs/cli.md | Connect ntfy-mac to your ntfy server. |
| Public topics need no account. | docs/cli.md | --anonymous reads public topics without an account |
| Notarized by Apple. | docs/install.md | notarized by Apple and stapled |
| Updates itself. | docs/install.md | The app updates itself (Sparkle). |
| Connects to one server at a time. | docs/settings.md | Server URL \| config.json: `url` |
| Steps to get ntfy notifications on your Mac and to hear from Claude Code when it waits for you. | docs/usage.md | ## Claude Code |
| Not affiliated with ntfy LLC. | README.md | Not affiliated with ntfy LLC. |
| The command line, every setting and how ntfy-mac works. | docs/how-it-works.md | The CLI is a second front end over the same core. |
| Every command with its flags, exit codes and error codes. | docs/cli.md | ## Exit codes |
| Every command with its flags, exit codes and error codes. | docs/cli.md | ## Error codes |
| Every app setting and the command that sets it. | docs/settings.md | Every setting the app's Settings window shows has a command. |
| Menu bar panel, History window, sounds, Shortcuts and scripts. | docs/usage.md | ## The History window |
| Menu bar panel, History window, sounds, Shortcuts and scripts. | docs/usage.md | ## Shortcuts, Spotlight and launchers |
| How the app holds the server connection, keeps history and notifies you. | docs/how-it-works.md | it holds the stream, posts notifications and writes the history |
| What to check when no notification or banner appears. | docs/troubleshooting.md | **No notifications appearing** |
