# Claims

Each sentence of the page (`src/words.ts`) and the words in this repo that prove it. `make site-check` fails when a sentence has no row, a row has no sentence, or the source no longer says so.

| Claim | Source | Words there |
|-|-|-|
| ntfy-mac is a native ntfy client for the Mac: a menu bar app with history, and a CLI for scripts and agents. | README.md | Native ntfy client for Mac. Menu bar app, searchable history, and a CLI for scripts and agents. |
| Free, MIT. macOS 15, Apple Silicon. | README.md | It is a Swift menu bar app for macOS 15 or later on Apple Silicon |
| Free, MIT. macOS 15, Apple Silicon. | LICENSE | MIT License |
| A script asks, you press a button, and the command prints your answer. | docs/cli.md | shows the question as a notification with a button per option and prints the option that was pressed |
| The menu bar panel says whether something needs you. | docs/usage.md | The menu bar panel says whether something needs you |
| Open messages stay until you press Done, and repeats share a row. | docs/usage.md | Open ones stay until done. |
| Buttons a sender attached work right there. | docs/usage.md | the `view` and `http` buttons of its newest message |
| Messages stay searchable on your Mac for 90 days, up to 1,000 per topic. | Sources/NtfyCore/History.swift | init(maxPerTopic: Int = 1000, maxAge: TimeInterval = 90 * 24 * 60 * 60) |
| ntfy-mac fetches what arrived while you were offline and drops duplicates. | README.md | recovers messages missed offline and drops duplicates |
| The priority of a message sets its sound and how long it stays on screen. | docs/how-it-works.md | Sound, interruption level, relevance score, auto-dismiss |
| Urgent and high alerts can repeat until you acknowledge them. | docs/how-it-works.md | Urgent and high notifications repeat until acknowledged when `reAlert` is on. |
| Quiet hours hold alerts back overnight and can let urgent ones through. | docs/settings.md | Urgent messages bypass quiet hours |
| Show a notification on this Mac, without a server. | docs/cli.md | Send a local notification through the app (no server needed). |
| Wait until a matching message arrives. | docs/usage.md | `wait` blocks until a message on the topic matches |
| Follow a topic as one JSON object per line. | docs/usage.md | `tail` always prints NDJSON, oldest first. |
| Every command can print JSON, and exit codes are stable. | README.md | Every command takes `--json`, exit codes are stable |
| Works with ntfy.sh or your own server. | README.md | Public topics, on ntfy.sh for example, need no account |
| Works with ntfy.sh or your own server. | README.md | enter your server URL |
| Public topics need no account. | README.md | Public topics, on ntfy.sh for example, need no account |
| Notarized by Apple. | docs/install.md | notarized by Apple and stapled |
| Updates itself. | README.md | The app is notarized and updates itself. |
| Connects to one server at a time. | docs/settings.md | Server URL \| config.json: `url` |
| Not affiliated with ntfy LLC. | README.md | Not affiliated with ntfy LLC. |
