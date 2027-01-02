# Usage

## Setup and settings

The first launch of the app opens a short welcome in two steps. First connect, with an access token or to a public topic without an account. Then allow notifications, send a test message to a topic and watch it arrive (everyone who follows that topic gets it), and choose whether ntfy-mac opens at login. You can run it again from **Settings → General → Set up again**.

Open **Settings** from the menu bar, or launch the app a second time. Changes apply as you make them and are written to the same `config.json` the CLI edits, so the window and the terminal never disagree. The one exception is the server: the URL and token are tested first, and saved only if the server accepts them. The token goes to the Keychain and is never shown again. Public topics need no token (`ntfy-mac setup --anonymous`). Every setting in the window has a command; [docs/settings.md](settings.md) is the table.

## The bell in the menu bar

The first sign that applies shows. A number appears only for what is new and open.

| Sign | Meaning |
|-|-|
| Warning triangle | Nothing can arrive until you fix something. |
| Crossed-out Wi-Fi | No connection for 2 minutes. |
| Crossed-out bell | Notifications are held (paused, presenting or in a meeting). |
| Bell with a badge | Something of priority 3 or higher arrived since you last looked and is unread. The number counts the new ones still open, up to "9+". |
| Bell | Nothing new. |

Opening the panel or the History window counts as looking. Muted topics and topics hidden from All messages never show on the bell.

## The panel

The menu bar panel says whether something needs you, and you settle it there with Done or Done All. Click the bell: below that answer are open groups from the last 24 hours, then new ones since your last look, six rows at most. Repeats share a row; the rest is only counted.

- **Open**: click a row to read it in History and mark it read. Open ones stay until done.
- **Buttons**: A panel row shows up to three buttons, either the options of a question from `ask` or the `view` and `http` buttons of its newest message. One click runs one. An answered question leaves the open rows. History shows the options under the question, then the answer.
- **Done** acknowledges every message of a row. It appears on hover or arrow-key selection, or when you reach it with Tab (System Settings > Keyboard > Keyboard navigation). VoiceOver finds it after its row.
- **Done All**, the check mark button at the top of the menu bar panel, does what Done does for everything shown or counted, including older open messages. A question that still waits for an answer stays until you answer it or press Done. New arrivals stay, and History keeps everything.
- **Read All**, the envelope button beside it, marks every message read and acknowledges nothing, so what is open stays open. In the panel, it leaves muted topics and topics hidden from All messages alone.

| Key | What it does |
|-|-|
| Up, Down | Choose a row |
| Return | Open the chosen row in History |
| 1, 2, 3 | In the panel, press the chosen row's buttons (after an answer, inactive until Up or Down). In the History list, answer the selected question |
| Cmd-D | Done, then on to the next row |
| Cmd-K | Done All |
| Shift-Cmd-K | Read All |
| Cmd-Y | Open History |
| P | Show the pause options; arrows choose, Return takes one |
| Escape | Close the options, then drop the choice, then close the panel |
| Cmd-, and Cmd-Q | Settings and Quit |

The panel's bell button holds notifications for an hour, until 8:00, until you resume, or an hour while presenting. Other lengths: `ntfy-mac pause --for 30m`.

## The History window

The window opens on Open, without the search or filters of last time, and in the size and with the sidebar width you left. A clicked notification or digest shows its messages instead. You can use the History window from the keyboard alone, and the same actions are in the Message menu.

| Key | What it does |
|-|-|
| Cmd-Y | Open History (also in the Window menu) |
| Up, Down | Choose a message |
| Return | Move the keyboard to the message text, never to a button |
| 1, 2, 3 | Answer the shown question, from the list |
| Escape | Go from the text back to the list; in the list, drop the selection |
| Cmd-F | Search; Escape clears it, a second Escape returns to the list |
| Option-Cmd-F | Find in the selected message; Escape returns to its text |
| Cmd-Plus, Cmd-Minus, Cmd-0 | Bigger text, smaller text, actual size (five sizes, kept) |
| Cmd-D | Done |
| Cmd-K | Done All: everything in the shown view |
| Shift-Cmd-K | Read All: mark the shown view read |
| Shift-Cmd-U | Mark as read or unread |
| Cmd-R | Remind in an hour |
| Shift-Cmd-C | Copy text |
| Cmd-O | Open link |
| Cmd-Delete | Delete, after asking you first |

Menu entries are grey when they cannot act, and every message action is off while a field, popover, sheet or question has the keyboard. After a delete, the next message is selected, or the previous one if you deleted the last. Closing a search, popover or question returns the keyboard to where it was.

## Shortcuts, Spotlight and launchers

ntfy-mac offers four actions, with no setup, to the Shortcuts app, Spotlight and launchers that run shortcuts. None opens a window, and the app starts in the background if it is not running.

| Action | What it does |
|-|-|
| Pause Alerts | Holds notifications for 30 minutes, 1 hour (default), until 08:00 or until resumed. |
| Resume Alerts | Ends a pause. |
| Clear Alerts | Like the panel's Done All, marks alerts read and stops their repeats. Name a topic to clear only that one. |
| Send Message | Publishes text with a priority to a topic on your server, without asking first. |

## Notification sounds

Default sounds per priority:

| Priority    | Sound | Focus mode     | Auto-dismiss |
| ----------- | ----- | -------------- | ------------ |
| 5 (urgent)  | Ping  | time-sensitive | stays        |
| 4 (high)    | Ping  | time-sensitive | stays        |
| 3 (default) | Pop   | normal         | 8 s          |
| 2 (low)     | Tink  | normal         | 5 s          |
| 1 (min)     | Tink  | normal         | 4 s          |

Override any of these:

```bash
ntfy-mac config sounds set 5 Sosumi    # Change urgent sound
ntfy-mac config sounds set 2 silent    # Make low-priority silent
ntfy-mac config dismiss set 3 15       # Default priority stays 15 s
ntfy-mac config dismiss set 5 never    # Urgent never auto-dismisses
ntfy-mac sounds                        # Preview all available sounds
```

Custom sounds can be added to `~/Library/Sounds/` (AIFF/WAV/CAF format).

The running app watches the config file, so changes apply without a restart.

Everything else the Settings window offers has a command too:

```bash
ntfy-mac config set reAlertIntervalSeconds 600           # re-alert every 10 min
ntfy-mac config set reAlert off                          # stop repeating urgent alerts
ntfy-mac config topic set builds --mute                  # store, never notify, hide from All messages
ntfy-mac config topic set builds --min-priority 4        # hold back anything below high
ntfy-mac config topic set updates --hide-from-all        # notify, but keep out of All messages
ntfy-mac config quiet-hours set --start 22:00 --end 07:00  # on, with urgent bypass and a digest
ntfy-mac config quiet-hours off                          # off, times kept
ntfy-mac config                                          # show it all
```

[docs/settings.md](settings.md) lists every setting, where it lives and the command that sets it.

## Run a script when a message arrives

A topic can start a program of yours for each new message, and you stay safe if you treat the message as untrusted input. Save the example script as `~/bin/on-build` and make it executable with `chmod 700 ~/bin/on-build`.

```bash
#!/bin/sh
# The whole message also arrives as JSON on stdin.
if [ "$NTFY_PRIORITY" -ge 4 ]; then
  printf '%s %s: %s\n' "$NTFY_TIME" "$NTFY_TITLE" "$NTFY_MESSAGE" >> "$HOME/urgent-builds.log"
fi
```

```bash
ntfy-mac config topic set builds --run ~/bin/on-build    # start it for each new message
ntfy-mac config topic set builds --run none              # stop
```

The app starts the file itself, without arguments and without a shell, so the script needs its `#!` line. It receives the message on stdin, as the object `ntfy-mac ls --json` prints, and in `NTFY_ID`, `NTFY_TOPIC`, `NTFY_TITLE`, `NTFY_MESSAGE`, `NTFY_PRIORITY`, `NTFY_TAGS` (comma-separated), `NTFY_TIME` and `NTFY_CLICK`. The rest of its environment is only `HOME`, `USER`, `TMPDIR` and `PATH` (`/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`), and never includes your token. Output is discarded.

Safety rules:

- Whoever may publish to the topic decides what the script reads, so quote every value, and never `eval` it or put it into a command line that a shell reads again.
- The script's path comes only from this Mac's config, never from a message, and nothing runs until you set it.
- Give the file by full path. It must be yours, executable and writable by nobody else, which is checked when you set it and again before each run.
- The server must be read with a token, and a script set for one server does not run for another.

The script runs once for each new message, one at a time per topic, and is ended after 60 seconds. When it ends, whatever it started and left running is ended too. Per topic, at most 20 messages wait and at most 10 runs start per minute, so a script publishing to its own topic cannot run away; the excess is skipped. Messages older than five minutes when they arrive, for example after a long sleep, start nothing. Mute, quiet hours and pause do not stop the script. A run that fails or is refused is logged, and `ntfy-mac doctor` shows the last one.

## Local notifications

Post a notification from the command line — no ntfy server involved. The app shows it, and `notify` starts the app if it is down. Without notification permission it exits 4. Useful for shell scripts, cron jobs, CI pipelines, or AI coding agent hooks.

```bash
ntfy-mac notify -m "Deploy complete"
ntfy-mac notify -t "Alert" -m "Disk usage above 90%" -p 5
ntfy-mac notify -m "Build passed" --tag white_check_mark
ntfy-mac notify -m "Click me" --url https://example.com
ntfy-mac notify -m "Temporary" -d 10                        # dismiss after 10s
echo '{"title":"T","body":"B"}' | ntfy-mac notify --json    # full payload via stdin
ntfy-mac notify --id build -m "50%"                          # name it
ntfy-mac notify --id build -m "done"                         # replaces the one above
ntfy-mac notify --clear build                                # off the screen, kept in history
ntfy-mac publish builds --id deploy -m "Deploying"           # the same, on every device
ntfy-mac publish builds --clear deploy
```

## Claude Code

Claude Code can tell you when it waits for you. Add this `Notification` hook to `~/.claude/settings.json`:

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

Add it to the hooks already there, never replace the file. The hook only tells you; it never answers a permission.

[The ntfy-mac skill](../skills/ntfy-mac/SKILL.md) teaches an agent to ask you a question and to send you a notification. Copy it for Claude Code:

```bash
mkdir -p ~/.claude/skills/ntfy-mac
curl -fsSL https://raw.githubusercontent.com/jkrumm/ntfy-mac/master/skills/ntfy-mac/SKILL.md -o ~/.claude/skills/ntfy-mac/SKILL.md
```

For agents that read `~/.agents/skills`, use `~/.agents/skills/ntfy-mac/` in both lines.

## Use from agents and scripts

`ntfy-mac` is built to be driven by a program: every command takes `--json`, exit codes are stable, and prompts appear only on a terminal.

```bash
ntfy-mac status --json                        # configured? app running? paused? counts
ntfy-mac glance --json                        # what is open, what recovered, what else arrived
id=$(ntfy-mac publish builds -m "Deploy v2?" -p 4 --json | jq -r .id)  # send to your ntfy server
ntfy-mac wait --topic builds --after "$id" --match '/^(yes|no)/i' --timeout 600 --json
ntfy-mac ask "Deploy v2?"                     # buttons on this Mac, prints Yes or No
ntfy-mac tail --topic alerts --follow         # NDJSON, one message per line
ntfy-mac ack --all --topic alerts             # clear what you have handled
```

**JSON mode.** With `--json`, stdout carries JSON and nothing else: one document per command, one per line for `tail`. Diagnostics, progress and prompts go to stderr in both modes. A failure prints `{"error":{"code":"not-found","exitCode":1,"message":"..."}}` on stdout and `Error: ...` on stderr, so branch on `error.code`.

**Exit codes.**

| Code | Meaning                                            |
| ---- | -------------------------------------------------- |
| 0    | Done                                               |
| 1    | Runtime failure; the error code says which         |
| 2    | Invalid flags or values; nothing was done          |
| 3    | The server rejected the token or wants a sign-in   |
| 4    | The app is not running, or a permission is missing |
| 7    | The ntfy server is unreachable                     |

**Wait for a human.** `wait` blocks until a message on the topic matches a substring or a `/regex/`, then prints it and exits 0. No match within `--timeout` seconds exits 1 with the error code `timeout`. To ask a question, publish it with `--json` and pass the printed id as `--after`: a reply counts even if it came before `wait` started, and your own question does not. Without `--after` only messages sent after `wait` started count, so pick a pattern your published message does not match. `wait` starts the app, and exits 1 with `not-subscribed` for a topic the app does not follow. `--ack` acknowledges the match through the app.

**Ask the user of this Mac.** `ntfy-mac ask` puts a question on this Mac's screen and prints the option the user pressed, with no ntfy server needed. Options are Yes and No unless you pass `--option` two or three times, and `--json` gives `id`, `answer`, `askedAt` and `answeredAt`. An answer exits 0. No answer within `--timeout` seconds (default 300) exits 1 with `timeout`, Ctrl-C with `cancelled`. While a pause, quiet hours or a meeting holds notifications back, nothing is asked and it exits 1 with `held`, saying why and until when, so your script can tell "no" from "never asked". Clicking the notification opens History and is no answer. The panel and History take the answer too. For another device, use `publish` and `wait`.

**Repeats in History.** The History window shows repeats of one message as one row per day, and a monitor's outage with its recovery as one row. Done, Mark Read and Delete on such a row take every message in it that the search and the filters match; opening it marks only the shown one read.

**See what needs you.** `ntfy-mac glance` groups repeats of one message into open (monitor still down, or unacknowledged priority 4 or 5), recovered, and other arrivals since your last look at the menu or the History window, else from the last 24 hours; `--since 2h` changes that window. Open groups with nothing in 24 hours are only counted, as "older", and messages held back by topic settings are left out. It works while the app is down, without starting it; `--json` gives the verdict line and groups with message ids for `ntfy-mac ack`.

**Read the history.** `ls`, `search`, `read` and `tail` read the history database directly, so they work while the app is down; they just see nothing new. `tail` always prints NDJSON, oldest first. `read` marks a message read unless you pass `--no-mark`.

**Check before you act.** `status` reports `configured`, `running`, `paused` and the permission state without changing anything. `doctor` is the full read-only check and exits non-zero when one fails.

**Discover the CLI.** `ntfy-mac schema --json` prints the command tree on one line: arguments with type, default, range and repeatability, what each command needs from the app and the server, and its error codes. The same data, rendered, lives in [docs/cli.md](cli.md), [docs/settings.md](settings.md) (every setting and its command) and [llms.txt](../llms.txt). Both are generated and checked in CI; do not edit them by hand.
