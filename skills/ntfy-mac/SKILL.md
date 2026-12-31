---
name: ntfy-mac
description: "Reach the person at this Mac: ask a question and get the answer, or send a notification."
---

# ntfy-mac

Run this before asking, to see what already waits for the person:

```sh
ntfy-mac glance
```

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

| Code | Meaning |
|-|-|
| 0 | Done |
| 1 | Failed; `--json` names the reason in `error.code` |
| 2 | Invalid flags or values; nothing was done |
| 3 | The server rejected the token |
| 4 | The app is not running, or a permission is missing |
| 7 | The ntfy server is unreachable |

`ntfy-mac <command> --help` tells more about one command.
