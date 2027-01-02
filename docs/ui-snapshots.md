# UI snapshots

`FORCE=1 make snapshots` (refused without `FORCE=1` or `CI=true`, see [Gate](gate.md)) builds the second app target, `NtfyMacSnapshots` (Debug, `SNAPSHOT_HARNESS`, own bundle id and derived-data path `.build/xcode-snap`, no CLI inside; `make snapshots-build` alone stops there), so the release app never contains the harness or its fixtures, and runs it through `scripts/snapshots.sh`: every window and the popover, drawn offscreen over in-memory fixtures in light and dark, into `.build/snapshots/<surface>-<state>-<light|dark>-<WxH>.png` (`SNAP_DIR` overrides it, `SNAP_ONLY=<substring>` draws one entry). A full run first deletes the earlier snapshot PNGs there, by name, and nothing else; a `SNAP_ONLY` run deletes nothing. The script starts 6 processes at once (`SNAP_JOBS=n` changes it), each with a share of the plan (`SNAP_SHARD=n/count`) and its log printed under its own heading; one failed process fails the target. `make snapshots-draw` draws again with the app already built, which is what CI calls. It needs no display, permission or real data (a temp `HOME` per process, no config, Keychain, network, notifications or visible windows). Use it to look at a UI change: read the PNGs, light and dark, and check them against the [window verdicts](design/verdicts.md); there is no golden file and no assertion. `SNAP_SET=release` draws only the six [pictures a release carries](release.md) instead, under their fixed names, and deletes nothing. They have their own short messages (`SnapshotReleaseFixtures.swift`), so no text is cut, and they are drawn in the blue accent and `en_US` whatever the Mac is set to.

Every picture is drawn at 2x, also on a Mac without a Retina display. The surfaces a release shows (the panel and History) are checked for that in both sets: `PictureSharpness` fails the run when text was drawn at 1x and enlarged. To check pictures that exist already, pass them to the built app: `.build/xcode-snap/Build/Products/Debug/NtfyMacSnapshots.app/Contents/MacOS/NtfyMacSnapshots --ui-snapshot-check <file.png>...` (a name containing `dark` is read as dark). What is drawn is `SnapshotPlan` (`Sources/NtfyAppLogic`, a test keeps it covering every window and settings section); the harness code is `App/Sources/Snapshots/`. The sidebar's glass is approximated, because AppKit cannot draw it offscreen.

Every pull request that builds the app draws the same pictures in CI and offers them for 7 days as the artifact `snapshots`: `gh run download <run> -n snapshots`, or the run's summary page.

A snapshot does not show glass or vibrancy as the screen does, so judge those in the real window.

## The real windows

`make gui-check` looks at the app's real windows: it builds the Release app and hands it to a throwaway macOS guest (`mac-guest`, `gui/`), where `gui/drive.swift` drives the menu bar panel, History and Settings by keys, clicks and the pointer against a local fake server, checking focus, selection, row counts and a tooltip of the panel and of History through accessibility. Run it by hand or by an agent, never from `check`, CI or a timer. It ends with an exit code and eight pictures in `.build/gui`, light and dark; the first step that fails is named, with `failure.png` and `failure.txt` beside them. Exit 75 of the guest command means no room now.

Where the snapshots differ from the screen, trust the guest:

- The real History has a full-height glass sidebar holding the window buttons, and toolbar items in glass capsules; a snapshot shows a flat title bar with the sidebar below it.
- The real panel is translucent and tinted by what lies behind it; a snapshot is opaque.
- A snapshot takes the accent colour of the Mac that draws it; the guest shows the app's own.
- A snapshot is drawn at a set size, so it does not show what size the real window gives its content.
