# Contributing

## Prerequisites

- macOS on Apple Silicon with Xcode and Swift 6.2 or later
- Bun (CI pins 1.5.0): the `Makefile` runs the `basalt-config` package with `bunx`, which downloads it on first use
- The pinned tools (SwiftLint, shellcheck, Periphery, XcodeGen) download into `.tools/` on first use, SHA-256 verified; do not install them with Homebrew
- SwiftLint, Periphery, XcodeGen and the lint base come from `basalt-config` (`scripts/swift-standard.sh` pins its version); `.swiftlint.base.yml` is written by it, so change rules in `.swiftlint.yml`

```bash
git clone https://github.com/jkrumm/ntfy-mac.git
cd ntfy-mac
```

## Workflow

```bash
make check            # the gate: format lint, SwiftLint, shellcheck, build, docs check, tests, installer test, app build
make check-fast       # the same without the app build and the installer test (no xcodebuild); builds nothing when only prose changed since the merge base (scripts/docs-only.sh)
make format           # write swift format changes
# `check`, `app`, `snapshots-build` and `snapshots` run xcodebuild and refuse outside CI (CI=true) unless FORCE=1; `package` and `install-macbook` set it
FORCE=1 make app      # build and ad-hoc sign NtfyMac.app into .build/xcode/Build/Products/Release
SIGN_IDENTITY=developer-id NOTARIZE=1 make app   # Developer ID, notarized and stapled (needs the team credentials)
make verify-signature APP=path MODE=--release    # check an app: signature, team, Hardened Runtime, ticket, Gatekeeper
make install-macbook  # (also with SIGN_IDENTITY=developer-id NOTARIZE=1) the MacBook pulls the app into ~/Applications (one ask-human approval dialog), then relaunches it
make analyze          # Periphery dead-code scan
make docs             # regenerate docs/cli.md, docs/settings.md and llms.txt from the CLI schema
```

`make check` is the full gate; CI runs the parts the changed paths call for (`basalt-changed.json`); `make check-fast` is the quick local tier. Never edit the generated docs by hand. A new command or setting needs a `CommandSpec` or `SettingsCatalog` entry first; `AGENTS.md` has the rules and `docs/layout.md` the layout.

A change a user can notice comes with a release note, one sentence in the same commit; `make check-fast` asks for it on a `feat` or `fix`:

```bash
"$(scripts/tools.sh changie)" new --kind Fixed --body "The update dialog shows what changed." --interactive=false
```

Commits follow [Conventional Commits](https://www.conventionalcommits.org). The `commit-msg` hook (lefthook, `scripts/check-commit-msg.sh`) checks the header and the 100-character line limit; CI runs commitlint with the conventional preset.

## Packaging

```bash
scripts/stamp-version.sh 2.0.0    # writes the version into Version.swift and App/project.yml (do not commit)
SIGN_IDENTITY=developer-id NOTARIZE=1 make package VERSION=2.0.0   # make app, then the files in dist/
make installer-check              # install.sh against a fake release in temp dirs
```

`make package` refuses a build whose CLI reports another version, so stamp first. The appcast embeds `.changes/<version>.md` and fails without it (`NOTES_FILE` points at another file). The tarball holds `NtfyMac.app/` and `LICENSE`; the `LICENSE` sibling stops Homebrew from stripping a lone top-level `.app`. `dist/` holds the tarball, `NtfyMac-<version>.zip` (the app alone, the Sparkle enclosure), `appcast.xml` and `SHA256SUMS`. `make package` refuses an app that is not Developer ID signed, notarized and stapled, and checks that the staple ticket survives both archives; `ALLOW_ADHOC=1` is for local packaging tests only and writes no appcast.

All signing goes through `scripts/sign.sh`. The default is ad-hoc (`make check`, `make app`, snapshots, CI). `SIGN_IDENTITY=developer-id` signs with the team's Developer ID Application certificate, Hardened Runtime and a secure timestamp, and re-signs Sparkle's helpers inside out; `NOTARIZE=1` adds the Apple submission and the staple. The script prints the submission id before it waits; if Apple does not answer within `NOTARY_TIMEOUT` (default 40m) or the run is killed, `RESUME_NOTARY_ID=<id> SIGN_IDENTITY=developer-id NOTARIZE=1 scripts/sign.sh <app>` waits on it without re-signing. With the App ID's Developer ID provisioning profile (`APPLE_DEVELOPER_ID_PROFILE_BASE64`, `NTFY_MAC_PROFILE` or the file under `~/.local/state/apple-developer/`) it embeds the profile and adds the time-sensitive entitlement (`App/NtfyMac.entitlements`); an ad-hoc build carries neither. The profile is never in the repo; on the mini the file is `ntfy-mac-developer-id.provisionprofile`. The portal capability for time-sensitive notifications cannot be set through the API (owner step, done 2026-11-14). The profile is regenerated with the API (`POST /v1/profiles`, `profileType MAC_APP_DIRECT`, the Developer ID certificate) and expires with that certificate. `scripts/verify-signature.sh` runs at the end of every signing run and can be called alone. On the mini the credentials come from `secrets-run` (`op://mini/apple-developer`); elsewhere from `APPLE_TEAM_ID`, `ASC_KEY_P8`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. The appcast is signed with the repo's Sparkle EdDSA key (`SPARKLE_ED_PRIVATE_KEY`, or `~/.local/state/apple-developer/sparkle-ntfy-mac-ed25519.key` on the mini); `scripts/tools.sh sparkle` pins the Sparkle tools.

`packaging/ntfy-mac.cask.rb.in` is the Homebrew cask template; `scripts/render-cask.sh <version> <sha256-of-the-zip>` fills it in.

## Release process

The **Release** workflow checks daily and releases by itself 7 days after the last release, or the next morning when a security fix waits. Such a release has no lead (the opening sentences of release notes). You can still release at once: Actions, Run workflow.

1. `make check` runs as a gate.
2. semantic-release reads the commits since the last tag and picks the version. Releasable types are `feat` (minor), `fix` and `perf` (patch); a `BREAKING CHANGE:` footer or `!` makes a major.
3. The notes come from the changie fragments, never from commit subjects: they become `.changes/<version>.md`, the text of the GitHub Release, of `CHANGELOG.md` and of the Sparkle update dialog; a release with no fragment is refused. The exec plugin then stamps the version, builds, signs with the Developer ID, notarizes, staples and packages `dist/`. The workflow fails before this step when a signing secret is missing: `APPLE_TEAM_ID`, `APPLE_DEVELOPER_ID_P12_BASE64`, `APPLE_DEVELOPER_ID_P12_PASSWORD`, `APPLE_DEVELOPER_ID_PROFILE_BASE64`, `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `SPARKLE_ED_PRIVATE_KEY`.
4. The GitHub plugin creates a draft release, uploads the tarball, the zip, `appcast.xml` and `SHA256SUMS`, then publishes it, so the assets exist before the release is visible. `.changes/` and `CHANGELOG.md` are committed back as `chore(release): <version> [skip ci]`.
5. The `tap` job downloads the published zip, verifies it against `SHA256SUMS`, renders `Casks/ntfy-mac.rb` in `jkrumm/homebrew-tap`, removes the old formula, keeps the `ntfy-mac` entry in `tap_migrations.json`, runs `brew style` and `brew audit --cask --online --strict` and pushes `chore(ntfy-mac): update to v<version>`.

`CHANGELOG.md` is rebuilt from `.changes/`; do not edit it. `make release-dry` previews the next release. Do not tag or publish by hand.
