<!-- about:start -->
# ntfy-mac

Native ntfy client for Mac. Menu bar app, searchable history, and a CLI for scripts and agents.

[![CI](https://github.com/jkrumm/ntfy-mac/actions/workflows/ci.yml/badge.svg)](https://github.com/jkrumm/ntfy-mac/actions/workflows/ci.yml) [![Scan](https://github.com/jkrumm/ntfy-mac/actions/workflows/security.yml/badge.svg)](https://github.com/jkrumm/ntfy-mac/actions/workflows/security.yml) [![Homebrew](https://img.shields.io/homebrew/v/ntfy-mac)](https://github.com/jkrumm/ntfy-mac) [![Licence](https://img.shields.io/github/license/jkrumm/ntfy-mac)](https://github.com/jkrumm/ntfy-mac)

[GitHub](https://github.com/jkrumm/ntfy-mac)
<!-- about:end -->

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-bar-dark.png">
    <img src="docs/images/menu-bar-light.png" alt="The menu bar panel: a verdict, the open messages, what is new, and counts for the rest" width="170">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/history-dark.png">
    <img src="docs/images/history-light.png" alt="The history window: topics, filters, a message with its actions and an attachment" width="500">
  </picture>
</p>

Reliable ntfy push messages on your Mac, plus a CLI for scripts and AI agents.

This app keeps the stream open, recovers messages missed offline and drops duplicates.

It is a Swift menu bar app for macOS 15 or later on Apple Silicon, notarized, self-updating and packaged as a Homebrew cask.

AI agents: read [llms.txt](llms.txt), run `ntfy-mac schema`, then `ntfy-mac schema <command> --json`.

## Why ntfy-mac

ntfy-mac keeps the stream open, recovers messages missed offline, drops duplicates, and maps ntfy priorities to sound, interruption level and auto-dismiss. It starts at login once you run `ntfy-mac login-item on`.

## Install

You need an Apple Silicon Mac, macOS 15 or later and a running ntfy server. Install the Homebrew cask:

```bash
brew install --cask jkrumm/tap/ntfy-mac
ntfy-mac setup
```

Or use the install script:

```bash
curl -fsSL https://raw.githubusercontent.com/jkrumm/ntfy-mac/master/install.sh | bash
ntfy-mac setup
```

The app is notarized and updates itself. See [installation](docs/install.md) for manual download, upgrading from 1.x, updating and uninstalling.

## Setup

Run `ntfy-mac setup` and enter your server URL and an access token from `https://<your-ntfy-server>/account` under "Access Tokens". Setup tests the connection and puts the token in the Keychain.

Public topics, on ntfy.sh for example, need no account:

```bash
ntfy-mac setup --anonymous --url https://ntfy.sh --topic <topic>
```

Or run `ntfy-mac setup`, leave the token empty and name the topics.

The Settings window and the CLI edit the same `config.json`. [Settings](docs/settings.md) lists every setting and its command.

## Use from agents and scripts

Every command takes `--json`, exit codes are stable, and prompts appear only on a terminal. An agent that needs a decision from you uses `ask`: it puts the question on this Mac, without a server, and prints the button you pressed. [The ntfy-mac skill](skills/ntfy-mac/SKILL.md) teaches it when to ask and when to notify, and [Usage](docs/usage.md#claude-code) shows how to install it. For a message someone else sends, `wait` blocks until a match arrives:

```bash
ntfy-mac ask "Deploy v2?" --option Now --option Tonight --option No
id=$(ntfy-mac publish builds -m "Deploy v2?" -p 4 --json | jq -r .id)
ntfy-mac wait --topic builds --after "$id" --match '/^(yes|no)/i' --timeout 600 --json
```

Point your agent to [llms.txt](llms.txt). `ntfy-mac schema` lists the commands and `ntfy-mac schema <command> --json` describes one. [Usage](docs/usage.md) covers the JSON contract, exit codes and waiting in detail.

## Shortcuts and Spotlight

Pause, resume and clear alerts, or send a message, from the Shortcuts app, Spotlight or a launcher. [Usage](docs/usage.md#shortcuts-spotlight-and-launchers) lists the four actions.

## Documentation

- [Usage](docs/usage.md): sounds, local notifications, agents
- [Troubleshooting](docs/troubleshooting.md)
- [How it works](docs/how-it-works.md)
- [CLI reference](docs/cli.md)
- [Contributing](docs/contributing.md)

## License

[MIT](LICENSE), Johannes Krumm

Not affiliated with ntfy LLC.
