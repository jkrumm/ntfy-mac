# Claims

Each sentence of the page (`src/words.ts`) and the words in this repo that prove it. `make site-check` fails when a sentence has no row, a row has no sentence, or the source no longer says so.

| Claim | Source | Words there |
|-|-|-|
| ntfy-mac is a native ntfy client for the Mac: a menu bar app with history, and a CLI for scripts and agents. | README.md | Native ntfy client for Mac. Menu bar app, searchable history, and a CLI for scripts and agents. |
| The menu bar panel shows what needs you. | docs/usage.md | The menu bar panel says whether something needs you |
| You answer with a button, and the script that asked gets your answer. | docs/cli.md | shows the question as a notification with a button per option and prints the option that was pressed |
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
| What arrived while you were offline is fetched later, without duplicates. | docs/how-it-works.md | a replay after a reconnect, or a poll that overlaps the stream, creates no second row or notification |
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
| Not affiliated with ntfy LLC. | README.md | Not affiliated with ntfy LLC. |
