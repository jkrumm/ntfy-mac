#!/usr/bin/env bash
# guest.sh — the steps of `make gui-check`, run INSIDE the throwaway guest by gui/check.sh. It starts the app against
# a local fake server, drives its real panel, History and Settings, and leaves their pictures in $GUEST_OUT, first in
# light and then in dark. The first step that fails ends the run with exit 1, with a picture of the screen.
set -euo pipefail

# The app's data and settings are rewritten below: never on a real Mac.
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || {
  echo "gui/guest.sh: refused, this is not a virtual machine: it runs through make gui-check only" >&2
  exit 1
}

work="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="${GUEST_OUT:?the guest command sets it}"
app="$work/NtfyMac.app"
driver="$work/gui-drive"
port=18080

tar -C "$work" -xzf "$work/NtfyMac.app.tar.gz"

# Every call that could stand (a prompt nobody answers) ends after <seconds>.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

# step <name> <verb> [argument]
step() {
  local name="$1"
  shift
  echo "step: $name"
  GUI_STEP="$name" GUI_LOOK="$look" limit 30 "$driver" "$@" && return 0
  echo "gui/guest.sh: failed at step '$name'" >&2
  limit 10 screencapture -x "$out/failure.png" || echo "no picture of the failure" >&2
  limit 20 "$driver" tree >"$out/failure.txt" || echo "no tree of the failure" >&2
  exit 1
}

stop_app() {
  pkill -x NtfyMac || return 0
  local tries=0
  while pgrep -x NtfyMac >/dev/null; do
    tries=$((tries + 1))
    [ $tries -le 50 ] || { echo "gui/guest.sh: the app did not quit" >&2; exit 1; }
    sleep 0.2
  done
}

# A first launch with a server, a token and six messages, none of them read.
start_app() {
  stop_app
  rm -rf "$HOME/.config/ntfy-mac" "$HOME/.local/share/ntfy-mac" "$HOME/Library/Application Support/ntfy-mac"
  mkdir -p "$HOME/.config/ntfy-mac"
  printf '{"url":"http://127.0.0.1:%s","token":"tk_guicheck000000000000000000000000","allowInsecure":true,"extraTopics":["gui-check"]}\n' \
    "$port" >"$HOME/.config/ntfy-mac/config.json"
  limit 30 open "$app"
  # Read from the history itself: `ntfy-mac status` also reads the token, and the Keychain asks the CLI, a second
  # binary, in a dialog that nobody answers here.
  local tries=0 count=""
  until count="$(limit 5 sqlite3 -readonly "$HOME/Library/Application Support/ntfy-mac/history.sqlite" \
    'select count(*) from message' 2>&1)" && [ "$count" = 6 ]; do
    tries=$((tries + 1))
    [ $tries -le 60 ] || { printf 'gui/guest.sh: the app did not store the six messages: %s\n' "$count" >&2; exit 1; }
    sleep 0.5
  done
}

nohup /usr/bin/python3 "$work/fake-ntfy.py" "$port" --messages "$work/gui/messages.json" >/tmp/fake-ntfy.log 2>&1 </dev/null &

# Puts the Finder in front, so that what follows has to bring the app forward itself.
leave_app() {
  limit 30 open -b com.apple.finder
  sleep 1
}

# draw <light|dark>: every step, with the pictures named after the appearance.
draw() {
  look="$1"
  step "$look: appearance" appearance "$look"
  start_app
  # The first opening only marks what was there as seen.
  step "$look panel: first opening" open-panel
  step "$look panel: first closing" key escape

  step "$look panel: open" open-panel
  step "$look panel: three open rows" expect-rows 3
  step "$look panel: pointer on Done All" hover "Done All"
  step "$look panel: its tooltip" expect-tooltip "Marks everything open here"
  step "$look panel: the panel stayed open" expect-rows 3
  step "$look panel: picture with the tooltip" shot "$out/tooltip-$look.png"
  step "$look panel: Down" key down
  step "$look panel: Down again" key down
  step "$look panel: the second row is chosen" expect-selected "Disk almost full"
  step "$look panel: picture" shot "$out/panel-$look.png"
  step "$look panel: Cmd-D" key cmd-d
  step "$look panel: one row fewer" expect-rows 2
  step "$look panel: the next row is chosen" expect-selected "Certificate expires soon"
  step "$look panel: P" key p
  step "$look panel: Escape closes the pause list" key escape
  step "$look panel: Escape drops the choice" key escape
  step "$look panel: Escape closes the panel" key escape
  step "$look panel: closed" expect-closed

  leave_app
  step "$look history: open the panel" open-panel
  step "$look history: Cmd-Y" key cmd-y
  step "$look history: the panel closed" expect-closed
  step "$look history: in front" expect-front
  # Before any click: only an active History takes Cmd-F straight from the key that opened it.
  step "$look history: Cmd-F at once" key cmd-f
  step "$look history: the search has the focus at once" expect-focus AXSearchField
  step "$look history: Escape leaves the search" key escape
  # History opens on Open: the two messages the panel left open.
  step "$look history: opens on what is open" expect-rows 2
  step "$look history: All messages" click "All messages"
  step "$look history: six messages" expect-rows 6
  step "$look history: pointer on Read All" hover "Read All"
  step "$look history: its tooltip" expect-tooltip "Marks everything here as read"
  step "$look history: Cmd-F" key cmd-f
  step "$look history: the search has the focus" expect-focus AXSearchField
  step "$look history: type" type demo
  step "$look history: two matches" expect-rows 2
  step "$look history: first Escape" key escape
  step "$look history: Escape empties the search" expect-rows 6
  step "$look history: the search keeps the focus" expect-focus AXSearchField
  step "$look history: second Escape" key escape
  step "$look history: the list has the focus" expect-focus Messages
  step "$look history: Down" key down
  step "$look history: the next message is selected" expect-selected "Queue is stuck"
  step "$look history: and open" expect-open "Queue is stuck"
  step "$look history: picture" shot "$out/history-$look.png"
  step "$look history: Delete" key delete
  step "$look history: confirm" click Delete
  step "$look history: one message fewer" expect-rows 5
  step "$look history: the next one is selected" expect-selected "Deploy done"

  step "$look settings: Cmd-," key cmd-,
  step "$look settings: open" expect-open "Connection"
  step "$look settings: picture" shot "$out/settings-$look.png"

  # Settings straight from the panel, with no window of the app open and another app in front.
  step "$look settings: close Settings" key cmd-w
  step "$look settings: close History" key cmd-w
  leave_app
  step "$look settings from panel: open the panel" open-panel
  step "$look settings from panel: Cmd-," key cmd-,
  step "$look settings from panel: the panel closed" expect-closed
  step "$look settings from panel: in front" expect-front
  step "$look settings from panel: open" expect-open "Connection"
  # Only the key window takes this one.
  step "$look settings from panel: Cmd-W at once" key cmd-w
  step "$look settings from panel: closed" expect-no-window
}

draw light
stop_app
draw dark
echo "gui/guest.sh: every step passed, ${SECONDS} s"
