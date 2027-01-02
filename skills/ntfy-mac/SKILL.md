---
name: ntfy-mac
description: "Reach the person at this Mac: ask a question and get the answer, or send a notification. Also set ntfy-mac up."
---

# ntfy-mac

Run this before asking, to see what already waits for the person:

```sh
ntfy-mac glance
```

## Set up

Install unless `ntfy-mac version` works: `brew install --cask jkrumm/tap/ntfy-mac`. Ask for the server, the topics and where the token sits in a password manager, never for the token. Pipe it from the manager's CLI into `ntfy-mac setup --url <server> --token - --topic <topic>`, never into an argument, a file or your output. A public topic needs none: `ntfy-mac setup --anonymous --url <server> --topic <topic>`.

Then set what the person wants (the values are examples) and check. A digest key is piped into `ntfy-mac config summary-key set`.

```sh
ntfy-mac config quiet-hours set --start 22:00 --end 07:00
ntfy-mac config set summary.enabled on
ntfy-mac config set summary.provider openai
ntfy-mac config set summary.endpoint https://llm.example.com/v1
ntfy-mac login-item on
ntfy-mac start
ntfy-mac publish builds -m "ntfy-mac is set up"
ntfy-mac doctor
```

Only the person can allow notifications (macOS asks, or System Settings, Notifications).

## Ask

Ask only for a decision a person must take. Never use it to approve a command.

```sh
ntfy-mac ask "Deploy v2 now?" --option Deploy --option Wait --detail "Tests pass. It adds a database column." --from "Coding agent" --timeout 600 --json
```

- The call blocks until there is an answer. Give your shell call more time than `--timeout` seconds, or run it in the background.
- `--json` prints `id`, `answer`, `askedAt` and `answeredAt`. Without `--option` the options are Yes and No.
- `error.code` `held` (a pause, quiet hours or a meeting, so nothing was asked) or `timeout` (no answer) is not a yes. Go on without the decision, or stop.

## Tell

Give progress one id, so each update replaces the last one. Clear it when the matter is settled.

```sh
ntfy-mac notify --id deploy -m "Deploying v2, step 2 of 3"
ntfy-mac notify --clear deploy
```

## Exit codes

0 done. 1 failed, `--json` names the reason in `error.code`. 2 invalid flags or values, nothing was done. 3 the server rejected the token. 4 the app is not running or a permission is missing. 7 the ntfy server is unreachable.

`ntfy-mac <command> --help` tells more about one command.
