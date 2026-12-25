# Open items (2.0)

Scope is the plan rows in `docs/plan/`. The finished wave log, history only, is `docs/waves/archive/PLAN.md`: read it when an edge case needs the reasoning behind a shipped change.

Still open, as recorded in the wave log and Issue 3214 (2026-11-24):

- **Owner checklist, Wave 7** (MacBook, one batch, after the next Release; run `scripts/clean-machine/macbook-state.sh` before and after each step):
  1. Direct: `ntfy-mac update` opens Sparkle's prompt, Install relaunches the app, `permission` stays `ALLOWED`, no new notification prompt.
  2. Homebrew, once the cask is in the tap: remove the direct copy, `brew install --cask jkrumm/tap/ntfy-mac`; one macOS "Open" confirmation, `permission` stays `ALLOWED`.
  3. The next `brew upgrade` after a release: `permission` stays `ALLOWED`.
  4. Focus: `ntfy-mac notify -p 5 -m test` breaks through a Focus.
- **Not covered:** the Mac App Store channel and the shared group (postponed); the formula keg as a channel; Intel and macOS 14 (unsupported); the production tap (no cask yet); a notification actually shown in the allowed state; Sparkle's scheduled update, and its menu row (not yet seen).
- **Issue 3214 log read:** after the app runs 2.1.1 or later and the Mac has slept and woken again, run from a Terminal with admin rights: `log show --last 1h --predicate 'subsystem == "com.jkrumm.ntfy-mac"'`. Look for `delivery: away`, `delivery: back, displays awake, N notification(s) owed`, `delivery: posted priority 5, re-alert` and `stream: paused -> connecting`. Not proven yet: the re-post at wake, the re-alert five minutes later, and a system sleep with the lid closed.
- **Owner decision:** `reAlert` defaults to on, so an upgrading 1.x user gets repeats for unacknowledged priority-5 messages (at most 12, one hour). Flip the default in `Config` if that is too loud.
- **Install without Command Line Tools:** `install-no-clt` fails on both macOS versions: `install.sh` exits 1 when the stapler opens the Command Line Tools dialog. Issue 1149, no fix recorded (archive: Wave 7 matrix).
- **Hand-off re-run:** the `together-direct-then-cask` hand-off check is FAIL until a Release is out: `CM_OLD=2.0.1 CM_NEW=<that version> scripts/clean-machine/matrix.sh run all together-direct-then-cask` (archive: Wave 7 finding 3).
- **Wave 5 MacBook check, no record that it ran:** stop the 1.x daemon, first launch, the sound per priority (system sound names through `UNNotificationSound(named:)` are untested), and the auto-dismiss times (4, 5 and 8 s; 4 and 5 stay). Drop it when a run or a decision settles it.
