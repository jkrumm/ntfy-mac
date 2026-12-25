# Install

Requires an Apple Silicon Mac on macOS 15 or later and a running [ntfy](https://ntfy.sh) server.

## Homebrew (recommended)

```bash
brew install --cask jkrumm/tap/ntfy-mac
ntfy-mac setup
```

A cask: the notarized app goes to `/Applications` and `ntfy-mac` is linked onto your PATH. The app updates itself (Sparkle). `brew upgrade` also updates a copy that is older than the tap, and leaves a copy alone that Sparkle has already brought to the tap's version. Either route keeps your config, history and token.

**Already installed with `brew install jkrumm/tap/ntfy-mac` (the 2.0 formula)?** Run `brew update`. The tap moved `ntfy-mac` from a formula to the cask, and Homebrew installs the cask for you and unlinks the formula. Then remove the old copy:

```bash
brew uninstall --formula ntfy-mac    # quit the old app first; config, history and notification permission stay
```

If `brew update` says it is "not automatically installing ... because the migration target is not trusted", run the two commands it prints (`brew trust --cask jkrumm/tap/ntfy-mac`, `brew install --cask jkrumm/tap/ntfy-mac`), then the uninstall above. Open the new app once afterwards: the one in `/Applications` replaces the Cellar copy and the `~/Applications` link from the formula's caveats, which the cask removes.

## curl

```bash
curl -fsSL https://raw.githubusercontent.com/jkrumm/ntfy-mac/master/install.sh | bash
ntfy-mac setup
```

The script downloads `ntfy-mac-<version>-arm64.tar.gz` and `SHA256SUMS` from the GitHub release, verifies the checksum before it extracts anything, checks that the app is Developer ID signed, notarized and stapled, and installs `NtfyMac.app` into `~/Applications` with `ntfy-mac` linked into `~/.local/bin`. It stops and installs nothing if a check fails. Rerun it to update. `NTFY_MAC_VERSION=2.0.0` pins a version; `NTFY_MAC_APP_DIR`, `NTFY_MAC_BIN_DIR` and `NTFY_MAC_NO_LAUNCH=1` change where it installs and whether it opens the app.

## Manual

Download `ntfy-mac-<version>-arm64.tar.gz` and `SHA256SUMS` from the [latest release](https://github.com/jkrumm/ntfy-mac/releases/latest), then:

```bash
shasum -a 256 -c --ignore-missing SHA256SUMS
tar -xzf ntfy-mac-<version>-arm64.tar.gz
mv NtfyMac.app ~/Applications/
ln -sfn ~/Applications/NtfyMac.app/Contents/MacOS/ntfy-mac ~/.local/bin/ntfy-mac
ntfy-mac migrate    # only when coming from 1.x
open ~/Applications/NtfyMac.app
```

The app is signed with a Developer ID, notarized by Apple and stapled, so macOS opens it without a warning. `spctl --assess --type execute ~/Applications/NtfyMac.app` shows what Gatekeeper makes of it.

## One install per Mac

Keep one copy of `NtfyMac.app`. A Homebrew copy and a curl copy share a bundle id and get in each other's way, so they must not coexist. `install.sh` refuses to run while a Homebrew copy exists; `brew upgrade ntfy-mac` updates that one, and `ntfy-mac update` updates a curl or manual one. `ntfy-mac doctor` warns when it finds a second copy, lists each with its channel and says which one is running. To drop one, run `brew uninstall ntfy-mac`, or delete the app and the `~/.local/bin/ntfy-mac` link. Config and history stay.

## Upgrading from 1.x

2.0 is a breaking release. A native Swift menu bar app replaces the 1.x bash daemon, a login item replaces the Homebrew service and the LaunchAgent (`brew services` no longer runs anything), and the token moves out of `config.json` into the Keychain.

Nothing to reconfigure. Install 2.0 over the old version (any of the methods above). The first launch, or `ntfy-mac migrate`, stops and removes the 1.x daemon, its LaunchAgent or brew service (and the service logs) and `ntfy-notify.app`, keeps your config and the message cursor, and moves the token into the Keychain. macOS ties notification permission to the app's bundle id, which changed, so allow notifications once more when the app asks. If Homebrew still has the 1.x formula, `ntfy-mac doctor` says so: run `brew uninstall ntfy-mac` (config and history stay), then install 2.0. If you installed 1.x with curl, 2.0 replaces `~/.local/bin/ntfy-mac` with a link into the app.

## Update & uninstall

```bash
ntfy-mac update               # the app opens its update prompt (Homebrew cask, curl and manual installs)
ntfy-mac update --check       # look for a newer release without installing it
ntfy-mac uninstall            # removes config, history, state, the token and the summary API key
```

`ntfy-mac uninstall` leaves the app itself. Remove it with `brew uninstall --cask ntfy-mac`, or delete `NtfyMac.app` and the `~/.local/bin/ntfy-mac` link for a curl or manual install.
