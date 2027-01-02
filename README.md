<p align="center"><img src="brand/readme-icon.png" alt="" width="96" height="96"></p>

<!-- about:start -->
# ntfy-mac

Native Mac ntfy client, self-reconnecting in the background. Menu bar, CLI for scripts and agents.

[![CI](https://github.com/jkrumm/ntfy-mac/actions/workflows/ci.yml/badge.svg)](https://github.com/jkrumm/ntfy-mac/actions/workflows/ci.yml) [![Scan](https://github.com/jkrumm/ntfy-mac/actions/workflows/security.yml/badge.svg)](https://github.com/jkrumm/ntfy-mac/actions/workflows/security.yml) [![Release](https://img.shields.io/github/v/release/jkrumm/ntfy-mac)](https://github.com/jkrumm/ntfy-mac/releases) [![Licence](https://img.shields.io/github/license/jkrumm/ntfy-mac)](https://github.com/jkrumm/ntfy-mac)

[Website](https://ntfy-mac.jkrumm.com) · [GitHub](https://github.com/jkrumm/ntfy-mac)
<!-- about:end -->

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://ntfy-mac.jkrumm.com/shots/panel-dark.png">
    <img src="https://ntfy-mac.jkrumm.com/shots/panel-light.png" alt="The menu bar panel: what is open with its buttons, what is new, and a count of the rest" width="360">
  </picture>
</p>

Alerts from ntfy.sh or your own server show in the panel with their sender's buttons and stay open until you press Done. Requires macOS 15 or later on Apple Silicon. It connects to one server at a time.

## Features

**Connection**

- **Wake and network**: When the Mac or its display wakes, or the network comes back, a lost connection is retried at once.
- **Silent connections**: A connection that stops sending keepalives is replaced.
- **Gaps**: What arrived while it was offline is fetched later, each message once, as long as the server still keeps it.
- **Says when it stops**: You get a notification when a rejected token stops it, and a note after a gap of more than an hour.

**Alerts**

- **Buttons**: Alerts carry the buttons their sender gave them.
- **Repeats until Done**: An urgent alert repeats until you press Done, up to twelve times.
- **Quiet hours and meetings**: Either can hold alerts back.
- **Topics**: Each topic can be muted or given a minimum priority.

**History**

- **Search**: History is searchable and goes back 90 days.
- **Away digest**: An optional digest of what you missed can be summed up by your Mac's own model or an endpoint you choose.

**Terminal and agents**

- **Questions**: A script can ask you a question and wait for the answer.
- **Settings**: Every setting of the app has a command.

**System**

- **Keychain**: Your access token is kept in the Keychain.
- **Shortcuts**: Shortcuts actions can pause, resume and clear alerts, or send a message.

## How it fits together

The menu bar is one view of the app that runs in the background.

```mermaid
flowchart TB
  menu["Menu bar and History"] --- app["The app, in the background<br/>Connection, history, notifications"]
  app --- command["The ntfy-mac command"]
  command --- agent["Your agent"]
```

## Install

```sh
brew install --cask jkrumm/tap/ntfy-mac
ntfy-mac setup
```

`ntfy-mac setup` asks for your server's address and an access token; public topics need no account. The app is notarized and updates itself. Other routes are in [Install](docs/install.md).

## Alerts with buttons

This request makes the first row in the picture above.

```sh
curl https://ntfy.example.com/alerts \
  -H "Title: Disk almost full on nas-01" \
  -H "Priority: urgent" \
  -H "Actions: view, Dashboard, https://nas.example.com; http, Prune, https://nas.example.com/prune; copy, Copy path, /mnt/tank" \
  -d "/mnt/tank is at 96%"
```

Repeats of an alert share one row. Quiet hours can hold alerts back overnight and still let urgent ones through ([Settings](docs/settings.md)).

## Use from agents and scripts

This command shows the question with buttons on this Mac, waits, and prints the button you pressed.

```sh
ntfy-mac ask "Deploy v2 to production?" --detail "14 commits, tests green"
```

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://ntfy-mac.jkrumm.com/shots/question-dark.png">
    <img src="https://ntfy-mac.jkrumm.com/shots/question-light.png" alt="The question in the menu bar panel, with the buttons Yes and No" width="360">
  </picture>
</p>

Every command takes `--json`, and exit codes are stable. Agents start with the [ntfy-mac skill](skills/ntfy-mac/SKILL.md) or [llms.txt](llms.txt); all commands are in the [CLI reference](docs/cli.md).

## Searchable history

Messages stay on your Mac for 90 days, up to 1,000 per topic.

```sh
ntfy-mac search deploy --since 1d
```

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://ntfy-mac.jkrumm.com/shots/history-dark.png">
    <img src="https://ntfy-mac.jkrumm.com/shots/history-light.png" alt="The History window: topics on the left, messages by day beside them" width="800">
  </picture>
</p>

## Documentation

- [Install](docs/install.md)
- [Usage](docs/usage.md)
- [Settings](docs/settings.md)
- [Troubleshooting](docs/troubleshooting.md)
- [How it works](docs/how-it-works.md)
- [CLI reference](docs/cli.md)
- [Contributing](docs/contributing.md)
- Guides: [ntfy notifications on a Mac](https://ntfy-mac.jkrumm.com/guides/ntfy-on-mac) and [Claude Code notifications with ntfy](https://ntfy-mac.jkrumm.com/guides/claude-code-ntfy)

## License

[MIT](LICENSE), Johannes Krumm

Not affiliated with ntfy LLC.
