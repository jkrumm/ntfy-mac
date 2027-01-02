APP := .build/xcode/Build/Products/Release/NtfyMac.app
SWIFT_FILES := Sources tests App/Sources App/Tests gui Package.swift
TOOLS := scripts/tools.sh
# SwiftLint, XcodeGen and Periphery, with the shared lint base: the version is pinned in the script (needs bun).
SWIFT_STANDARD := $(CURDIR)/scripts/swift-standard.sh
APP_INTENTS := PauseAlertsIntent ResumeAlertsIntent ClearAlertsIntent SendMessageIntent
# These xcodebuilds only compile, or test offscreen views: no simulator, signing identity, Keychain or window on screen.
# So each takes an ordinary test slot on the mini (--build), not the one Apple slot; bare where there is no factory.
# A step that needs the host drops --build and ends its --name in -apple. APPLE_JOBS=0 lifts the job cap.
BUILD_SLOT := bunx --package basalt-config@2.2.0 basalt-apple-slot --build

.PHONY: site-check ci-lint ci-lint-mac check-compile ci-mtimes-test build-tests ci-select-test ci-warm-plan-test release-pictures-test ci-cold-retry-test test-failures-test apple-guard verify-signature check check-fast check-fast-run check-fragment release-notes-test release-due-test release-run-test release-dry preflight toolchain format lint-format lint lint-sh analyze build test app snapshots snapshots-build snapshots-draw view-tests view-tests-build package installer-check docs docs-check install-macbook gui-check cask-check

check: apple-guard check-fragment test-failures-test ci-cold-retry-test ci-mtimes-test ci-select-test ci-warm-plan-test release-notes-test release-due-test release-run-test release-pictures-test toolchain lint-format lint lint-sh build docs-check test installer-check app

# `app` (and so `check`) and `snapshots` are CI's job; a lead that changed a window also runs `snapshots` (AGENTS.md
# "Gate"): an xcodebuild is heavy, and the mini's test slots are shared. A pull
# request's CI builds the snapshot harness (App/Sources/Snapshots, target NtfyMacSnapshots, Debug), draws it and offers
# the pictures for download; the Release app is built after the merge (job `warm`). These targets run when CI=true
# (GitHub Actions sets it) or FORCE=1; `package` and `install-macbook` set it for the `app` they need. `check` lists the guard
# first, so a refusal costs nothing instead of coming after the whole gate.
apple-guard:
	@[ "$(CI)" = true ] || [ "$(FORCE)" = 1 ] || { \
		echo "refused: this runs xcodebuild, which is left to CI. Use 'make check-fast' locally;" \
			"FORCE=1 make <target> runs it here (to reproduce a CI failure, or for a Makefile, CI or signing change)."; \
		exit 1; }

# The lead's tier (project.yaml `checks.fast`): everything `check` runs except the Release xcodebuild (`app`) and the
# installer test. CI runs those two as well, in the Mac jobs the changed paths call for (basalt-changed.json).
# A tree whose only changes since the merge base are prose nothing reads (scripts/docs-only.sh) has nothing to build:
# a fresh worktree would spend about two minutes of the test slot compiling it cold. CI=true never skips.
check-fast:
	@if [ "$(CI)" != true ] && scripts/docs-only.sh; then \
		echo "check-fast: only prose changed since the merge base; nothing to build, lint or test"; \
	else \
		$(MAKE) check-fast-run; \
	fi

# Tests of the scripts; none of them builds the package.
SCRIPT_TESTS := ci-cold-retry-test ci-mtimes-test ci-select-test ci-warm-plan-test release-notes-test release-due-test release-run-test release-pictures-test test-failures-test

# The linters come first: they need no build and fail most red runs.
check-fast-run: preflight check-fragment $(SCRIPT_TESTS) check-compile

# CI splits the gate into jobs (docs/gate.md): everything but the compile is `ci-lint` (no Mac: job `lint`, on Linux) and
# `ci-lint-mac` (job `check`, before its build), `check-compile` is the compile.
ci-lint: lint-sh check-fragment $(SCRIPT_TESTS)

ci-lint-mac: lint-format lint installer-check

check-compile: toolchain build docs-check test

# The linters of `check-fast` alone, run before taking a test slot (AGENTS.md "Gate").
preflight: lint-format lint lint-sh

# Not part of `check`: it needs Homebrew. Run by .github/workflows/cask.yml and by the Release run before it tags.
cask-check:
	bash scripts/check-cask.sh

# Release-notes gate: a feat or fix commit under the product paths needs a changie fragment (AGENTS.md "Release
# notes"). It compares with origin/master, so in CI on a push the range is empty and the release backstops it.
check-fragment:
	bash scripts/check-fragment.test.sh
	bash scripts/check-fragment.sh origin/master

# What a retried CI build removes before it runs again (docs/gate.md).
ci-cold-retry-test:
	bash scripts/ci-cold-retry.test.sh

# The file times CI sets so that a restored build cache counts (docs/gate.md).
ci-mtimes-test:
	bash scripts/ci-mtimes.test.sh

# basalt-changed.json, which picks the Mac jobs CI starts (needs bun).
ci-select-test:
	bash scripts/ci-select.test.sh

ci-warm-plan-test:
	bash scripts/ci-warm-plan.test.sh

# The failed tests named at the end of a red `make test` (needs jq).
test-failures-test:
	bash scripts/test-failures.test.sh

# scripts/release-notes.mjs and its title handling, against a throwaway checkout and the pinned changie (node:test).
release-notes-test:
	node --test scripts/release-notes.test.mjs

# Whether the Release workflow's daily run cuts a release.
release-due-test:
	bash scripts/release-due.test.sh

# The Release step: a master that moves during the run is released, or the run is red.
release-run-test:
	bash scripts/release-run.test.sh

# scripts/release-pictures.mjs: the pictures the release text gets, marked so a second run adds none (node:test).
release-pictures-test:
	node --test scripts/release-pictures.test.mjs

# The release notes the Release workflow would publish for HEAD, from a semantic-release dry run against a throwaway
# local remote: no tag, no push, no GitHub call. Needs npx (Node >= 22.14).
release-dry:
	scripts/release-dry.sh

# Runs once, as the first step of `check`. Fails closed: an unparseable version is an error.
# The other targets skip it: Package.swift's tools version already rejects a Swift older than 6.2.
toolchain:
	@xcodebuild -version | head -1
	@swift --version 2>&1 | head -1
	@swift --version 2>&1 | sed -nE 's/.*Swift version ([0-9]+)\.([0-9]+).*/\1 \2/p' | head -1 | \
		awk '{ seen = 1; if ($$1 < 6 || ($$1 == 6 && $$2 < 2)) bad = 1 } \
			END { if (!seen) { print "cannot parse the Swift version"; exit 1 } \
			if (bad) { print "Swift >= 6.2 required"; exit 1 } }'

format:
	swift format --in-place -r $(SWIFT_FILES)

lint-format:
	swift format lint --strict -r $(SWIFT_FILES)

lint:
	$(TOOLS) --self-test
	$(SWIFT_STANDARD) check
	"$$($(SWIFT_STANDARD) tool swiftlint)" lint --strict --no-cache

lint-sh:
	"$$($(TOOLS) shellcheck)" install.sh scripts/*.sh scripts/clean-machine/*.sh gui/*.sh

# Not part of `check` yet: joins once the tree is clean.
analyze:
	"$$($(SWIFT_STANDARD) tool periphery)" scan

# A factory native step (project.yaml `native: true`; only there is FACTORY_SOCKET_DIR set) runs on the MacBook in a
# sandbox, with the command line tools and no Xcode. SwiftPM's own sandbox cannot nest in it, the build goes to the step
# host's per-project cache (the tree is a fresh copy each run), and without the plugin path the command line tools drop
# the TestingMacros plugin at random.
ifdef FACTORY_SOCKET_DIR
SWIFT_STEP_FLAGS := --disable-sandbox --scratch-path "$(XDG_CACHE_HOME)/build" \
	-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
# Two steps of one repo share this scratch path on a MacBook lane, and SwiftPM's build database admits one writer at a time
# ("database is locked"). The SwiftPM build and test calls of a step queue on a lock beside the cache instead of failing.
SWIFT := lockf -k "$(XDG_CACHE_HOME)/swift.lock" swift
else
SWIFT := swift
endif

# SwiftPM compiles with one swift-frontend per core. Uncapped on the mini's 12 cores that peaked at 4.2 GiB (the fast step's
# budget is 2 GiB); 4 jobs peak near 1.9 GiB for about 13 s more on a cold tree. Override with SWIFT_JOBS=n.
SWIFT_JOBS ?= 4

# A local build carries no index store and no debug info: they were 0.15 of a worktree's 0.89 GiB, and every live lead
# holds such a tree. CI keeps both, so its build cache is unchanged. For a debugger: make build SWIFT_LEAN_FLAGS=
ifneq ($(CI),true)
SWIFT_LEAN_FLAGS := --disable-index-store -debug-info-format none
endif

build:
	$(SWIFT) build -j $(SWIFT_JOBS) $(SWIFT_STEP_FLAGS) $(SWIFT_LEAN_FLAGS)

# Everything `test` compiles, without running it: the step CI may retry cold (scripts/ci-cold-retry.sh).
build-tests:
	$(SWIFT) build -j $(SWIFT_JOBS) $(SWIFT_STEP_FLAGS) $(SWIFT_LEAN_FLAGS) --build-tests

# test-watch.sh prints the thread stacks of a test run that stands still and names the failed tests of a red one. FILTER=<regex> runs part of the suite under the
# same job cap. The factory sets FACTORY_JUNIT_DIR to read the name of a failed test from the XML written there.
test:
	scripts/test-watch.sh $(SWIFT) test -j $(SWIFT_JOBS) $(SWIFT_STEP_FLAGS) $(SWIFT_LEAN_FLAGS) $(if $(FILTER),--filter '$(FILTER)') \
		$${FACTORY_JUNIT_DIR:+--parallel --xunit-output "$$FACTORY_JUNIT_DIR/test.xml"}

# Regenerates docs/cli.md, docs/settings.md and llms.txt from the debug CLI's `schema --json`. Offline: temp config and
# data dirs, no app, no Keychain. `docs-check` writes to a temp dir and fails when the checked-in files differ.
DOCS_GEN := scripts/generate-cli-docs.swift
DOCS_SCHEMA = NTFY_MAC_CONFIG_DIR="$$tmp/config" NTFY_MAC_DATA_DIR="$$tmp/data" \
	"$$($(SWIFT) build $(SWIFT_STEP_FLAGS) --show-bin-path)/ntfy-mac" schema --json > "$$tmp/schema.json"

docs: build
	@tmp=$$(mktemp -d) && trap 'rm -rf "$$tmp"' EXIT && $(DOCS_SCHEMA) && \
		swift $(DOCS_GEN) "$$tmp/schema.json"

docs-check: build
	@tmp=$$(mktemp -d) && trap 'rm -rf "$$tmp"' EXIT && $(DOCS_SCHEMA) && \
		swift $(DOCS_GEN) "$$tmp/schema.json" --out "$$tmp/out" > /dev/null && \
		diff -u docs/cli.md "$$tmp/out/docs/cli.md" && \
		diff -u docs/settings.md "$$tmp/out/docs/settings.md" && diff -u llms.txt "$$tmp/out/llms.txt" || \
		{ echo "docs are stale: run 'make docs' and commit the result"; exit 1; }

app: apple-guard
	cd App && "$$($(SWIFT_STANDARD) tool xcodegen)" generate
	$(BUILD_SLOT) --name ntfy-mac-app scripts/build-app.sh .build/xcode
	scripts/sign.sh $(APP)
	@# Shortcuts and Spotlight read this file, which only xcodebuild writes: an intent missing here is never offered.
	@data=$(APP)/Contents/Resources/Metadata.appintents/extract.actionsdata; \
	test -r "$$data" || { echo "the bundle has no App Intents metadata: $$data"; exit 1; }; \
	for intent in $(APP_INTENTS); do \
		plutil -extract "actions.$$intent" json -o - "$$data" >/dev/null || \
			{ echo "app intent $$intent could not be read from $$data"; exit 1; }; \
	done
	test -x $(APP)/Contents/MacOS/ntfy-mac
	$(APP)/Contents/MacOS/ntfy-mac version

# UI snapshots: a review aid, not a test. A second app target with the SNAPSHOT_HARNESS flag (built Debug, its own
# derived-data path, so the release app never contains the harness) draws every window and the popover offscreen,
# in light and dark, into SNAP_DIR. Isolated: temp HOME, in-memory fixtures, no real config, Keychain, network,
# notifications or windows on screen.
SNAP_APP := .build/xcode-snap/Build/Products/Debug/NtfyMacSnapshots.app
SNAP_DIR ?= .build/snapshots

snapshots-build: apple-guard
	cd App && "$$($(SWIFT_STANDARD) tool xcodegen)" generate
	APP_SCHEME=NtfyMacSnapshots APP_CONFIGURATION=Debug \
		$(BUILD_SLOT) --name ntfy-mac-snapshots scripts/build-app.sh .build/xcode-snap
	scripts/sign.sh $(SNAP_APP)

snapshots: snapshots-build snapshots-draw

# Draws with the snapshot app already built (CI builds it in a step of its own); SNAP_JOBS=n sets the processes.
snapshots-draw:
	scripts/snapshots.sh $(SNAP_APP)/Contents/MacOS/NtfyMacSnapshots "$(SNAP_DIR)"

# Tests of the views (App/Tests): the menu bar panel in an offscreen window, walked as VoiceOver sees it and driven with
# key events. No host app, and the snapshot fixtures instead of real config, Keychain or network. It shares the snapshot
# build's derived data.
view-tests: apple-guard
	cd App && "$$($(SWIFT_STANDARD) tool xcodegen)" generate
	$(BUILD_SLOT) --name ntfy-mac-view-tests scripts/view-tests.sh .build/xcode-snap

# The build of `view-tests` alone, which CI's job `warm` runs so the cache holds it.
view-tests-build: apple-guard
	cd App && "$$($(SWIFT_STANDARD) tool xcodegen)" generate
	$(BUILD_SLOT) --name ntfy-mac-view-tests scripts/view-tests.sh .build/xcode-snap --build-only

# Checks an app's signature: make verify-signature [APP=path] [MODE=--developer-id|--release].
verify-signature:
	scripts/verify-signature.sh $(APP) $(MODE)

# Builds, signs and packages the release assets into dist/. The version must already be stamped into the
# tree (scripts/stamp-version.sh); package.sh refuses a CLI that reports another version. It also refuses an app
# that is not Developer ID signed, notarized and stapled: run it with SIGN_IDENTITY=developer-id NOTARIZE=1.
# ALLOW_ADHOC=1 skips that for local packaging tests (no appcast).
package:
	@test -n "$(VERSION)" || { echo "usage: make package VERSION=x.y.z"; exit 1; }
	$(MAKE) app FORCE=1
	scripts/package.sh $(VERSION)

# install.sh against a fake release: temp HOME and dirs, no app build, no launch.
installer-check:
	scripts/test-install.sh

# The website (site/, ntfy-mac.jkrumm.com): its own lockfile and build, then site/check.ts: each command on the page is in
# docs/cli.md and each claim has a source. Not part of `check`; .github/workflows/site.yml runs it on a pull request
# that touches the site. GH_TOKEN is optional (the build lists the releases for the app's pictures).
site-check:
	cd site && bun install --frozen-lockfile && bun run build && bun run check

# The real panel, History and Settings in a throwaway macOS guest, driven by keyboard (gui/): eight pictures in
# .build/gui. By hand or by an agent, never from `check`, CI or a timer.
gui-check:
	$(MAKE) app FORCE=1
	gui/check.sh $(APP) .build/gui

# Installs the app into ~/Applications on the MacBook by pulling: the MacBook rsyncs the bundle from the mini, checks
# the signature, quits the running copy and opens the new one. The mini's iumac key runs a fixed verb list only, so
# the one MacBook-side command goes through ask-human.sh (one approval dialog, scripts/install-macbook.sh). The app
# is ad-hoc signed unless SIGN_IDENTITY=developer-id NOTARIZE=1 make install-macbook builds the Developer ID
# signed, notarized and stapled app (needs the team's credentials, see scripts/sign.sh).
install-macbook: FORCE = 1
install-macbook: app
	scripts/install-macbook.sh $(APP)
