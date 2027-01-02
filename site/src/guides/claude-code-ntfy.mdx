---
title: Claude Code notifications with ntfy
description: Get an ntfy notification on your Mac and your phone when Claude Code waits for you.
date: 2027-01-01
---
Claude Code can tell you when it waits for you. A Notification hook shows that alert on your Mac through ntfy-mac and can send it to your phone. The hook only tells you and never answers a permission. Set up ntfy-mac first: [How to get ntfy notifications on a Mac](/guides/ntfy-on-mac).

## Add the hook

1. Add this hook to `~/.claude/settings.json`, next to the hooks already there. Never replace the file.

```json
{
  "hooks": {
    "Notification": [
      {
        "matcher": "permission_prompt|idle_prompt|agent_needs_input",
        "hooks": [{ "type": "command", "command": "ntfy-mac notify --json" }]
      }
    ]
  }
}
```

The matcher names three notification types from Claude Code's hooks reference, checked on 1 January 2027: `permission_prompt`, `idle_prompt` and `agent_needs_input`.

## Send the alert to your phone

1. Add a second entry to that matcher's `hooks` list, with `"type": "command"` and this `curl`, using your topic name.

```sh
curl -s -d 'Claude Code is waiting' https://ntfy.sh/<your-topic>
```

2. Subscribe to that topic in the ntfy app on your phone.

ntfy.sh has no sign-up, so a topic name works like a password. Pick a long random name or run your own server. Anyone who reads the settings file gets the topic name and can read your alerts.

## Ask a question and wait for the answer

An agent can ask you on this Mac and read your answer with this command.

```sh
ntfy-mac ask "Deploy v2 to production?" --option Yes --option No
```

It shows the question with a button per option and prints the one you press. Without an answer in time, it fails.

All flags are in the [CLI reference](https://github.com/jkrumm/ntfy-mac/blob/master/docs/cli.md).
