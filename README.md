<p align="center"><img src="brand/readme-icon.png" alt="" width="96" height="96"></p>

<!-- about:start -->
# ntfy-mac

Native ntfy client for Mac. Menu bar app, searchable history, and a CLI for scripts and agents.

[![CI](https://github.com/jkrumm/ntfy-mac/actions/workflows/ci.yml/badge.svg)](https://github.com/jkrumm/ntfy-mac/actions/workflows/ci.yml) [![Scan](https://github.com/jkrumm/ntfy-mac/actions/workflows/security.yml/badge.svg)](https://github.com/jkrumm/ntfy-mac/actions/workflows/security.yml) [![Release](https://img.shields.io/github/v/release/jkrumm/ntfy-mac)](https://github.com/jkrumm/ntfy-mac/releases) [![Licence](https://img.shields.io/github/license/jkrumm/ntfy-mac)](https://github.com/jkrumm/ntfy-mac)

[Website](https://ntfy-mac.jkrumm.com) · [GitHub](https://github.com/jkrumm/ntfy-mac)
<!-- about:end -->

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://ntfy-mac.jkrumm.com/shots/panel-dark.png">
    <img src="https://ntfy-mac.jkrumm.com/shots/panel-light.png" alt="The menu bar panel: what is open with its buttons, what is new, and a count of the rest" width="340">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://ntfy-mac.jkrumm.com/shots/history-dark.png">
    <img src="https://ntfy-mac.jkrumm.com/shots/history-light.png" alt="The History window: topics on the left, messages by day beside them" width="640">
  </picture>
</p>

ntfy-mac is a native ntfy client for the Mac: a menu bar app with history, and a CLI for scripts and agents.

It is a Swift menu bar app for macOS 15 or later on Apple Silicon.

## Install

```bash
brew install --cask jkrumm/tap/ntfy-mac
ntfy-mac setup
```

`ntfy-mac setup` asks you to enter your server URL and an access token.

Public topics, on ntfy.sh for example, need no account:

```bash
ntfy-mac setup --anonymous --url https://ntfy.sh --topic <topic>
```

The app is notarized and updates itself. [Install](docs/install.md) has the other routes.

## Use from agents and scripts

Every command takes `--json`, exit codes are stable.

A script asks, you press a button, and the command prints your answer.

```sh
ntfy-mac ask "Deploy v2 to production?" --option Yes --option No
```

Wait until a matching message arrives.

```sh
ntfy-mac wait --topic builds --match approve --timeout 600
```

For agents: the [ntfy-mac skill](skills/ntfy-mac/SKILL.md), [llms.txt](llms.txt) and the [CLI reference](docs/cli.md).

## What it does

- The app keeps the stream open, recovers messages missed offline and drops duplicates.
- The menu bar panel says whether something needs you.
- Open messages stay until you press Done, and repeats share a row.
- Buttons a sender attached work right there.
- Messages stay searchable on your Mac for 90 days, up to 1,000 per topic.
- The priority of a message sets its sound and how long it stays on screen.
- Urgent and high alerts can repeat until you acknowledge them.
- Quiet hours hold alerts back overnight and can let urgent ones through.
- Show a notification on this Mac, without a server.

It connects to one server at a time.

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
