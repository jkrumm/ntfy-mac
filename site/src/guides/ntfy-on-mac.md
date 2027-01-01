---
title: How to get ntfy notifications on a Mac
description: Three ways to get ntfy notifications on a Mac, with the steps and one limit of each.
date: 2027-01-01
---
Three ways get ntfy notifications onto a Mac: the web app from Safari, the ntfy command line client and ntfy-mac. Each one's steps and its one limit were checked on 1 January 2027: the two ntfy ways against ntfy's own documentation, ntfy-mac against this project's docs.

## The web app from Safari

1. Open https://ntfy.sh/app in Safari, or your self-hosted server's address.
2. Type the topic name and click Subscribe.
3. Open the Share menu and choose Add to Dock. This needs macOS 14 (Sonoma) or later.

**Limit:** The browser or the installed web app must be open for notifications to reach the Mac, although the ntfy tab can stay closed.

On a self-hosted server, set up Web Push before using the installed app:

- `NTFY_WEB_PUSH_PUBLIC_KEY` and `NTFY_WEB_PUSH_PRIVATE_KEY`: a VAPID key pair
- `NTFY_WEB_PUSH_FILE`: the database of subscriptions
- `NTFY_WEB_PUSH_EMAIL_ADDRESS`: a contact address

## The ntfy command line client

1. Install it with Homebrew (`brew install ntfy`, a community formula) or use the macOS binary from ntfy's install page.
2. Write the subscription into `~/Library/Application Support/ntfy/client.yml`. On a self-hosted setup, put the server address in `default-host`.

```yaml
default-host: https://ntfy.sh
subscribe:
  - topic: alerts
    command: 'osascript -e "on run argv" -e "display notification (item 1 of argv)" -e "end run" "$message"'
    if:
      priority: high,urgent
```

3. Run `ntfy subscribe --from-config`. A high or urgent message on `alerts` then runs the `osascript` command, which shows the notification. The message goes in as an argument, so its text cannot change the script.

**Limit:** The client shows no notification by itself; only the command you write makes one.

## ntfy-mac

ntfy-mac is a menu bar app.

1. Install it with `brew install --cask jkrumm/tap/ntfy-mac`.
2. Connect with `ntfy-mac setup`.
3. Follow a topic with `ntfy-mac subscribe <topic>`.

**Limit:** It runs only on Apple Silicon Macs with macOS 15 or later, and it connects to one server at a time.

Using Claude Code? [Claude Code notifications with ntfy](/guides/claude-code-ntfy) adds an alert for when it waits for you.
