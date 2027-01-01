#!/usr/bin/env bash
# Pinned dev tools for macOS arm64 (changie and shellcheck for Linux x86_64 too, for CI's `lint` job): download, verify
# SHA-256, cache in .tools/, print the binary path.
# Usage: scripts/tools.sh <sparkle|changie|shellcheck>
#        (sparkle prints bin/generate_appcast; sign_update sits in the same directory)
#        scripts/tools.sh --self-test   (proves a checksum mismatch is rejected)
# SwiftLint, XcodeGen and Periphery come from scripts/swift-standard.sh.
# Bump a tool by changing its version and checksum below (checksum: `gh release view` asset digest).
# The tool variables are read through indirect expansion (${!var}), which shellcheck cannot follow.
# shellcheck disable=SC2034
set -euo pipefail

# Sparkle's release tools (generate_appcast, sign_update). The archive is a .tar.xz.
# Digest: `gh api repos/sparkle-project/Sparkle/releases/tags/<version>` (assets[].digest).
SPARKLE_VERSION="2.10.1"
SPARKLE_URL="https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"
SPARKLE_SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
SPARKLE_BIN="bin/generate_appcast"

# changie builds the release notes and CHANGELOG.md from the fragments in .changes/ (.changie.yaml).
# Digest: `gh api repos/miniscruff/changie/releases/tags/v<version>` (assets[].digest).
CHANGIE_VERSION="1.26.0"
CHANGIE_URL="https://github.com/miniscruff/changie/releases/download/v${CHANGIE_VERSION}/changie_${CHANGIE_VERSION}_darwin_arm64.tar.gz"
CHANGIE_SHA256="ba1a14e0eb220fb9c7d4dc90af462e7f7178a313cdb1299a17aafbb37838a458"
CHANGIE_BIN="changie"

# Digest: `gh api repos/koalaman/shellcheck/releases/tags/v<version>` (assets[].digest).
SHELLCHECK_VERSION="0.12.0"
SHELLCHECK_URL="https://github.com/koalaman/shellcheck/releases/download/v${SHELLCHECK_VERSION}/shellcheck-v${SHELLCHECK_VERSION}.darwin.aarch64.tar.xz"
SHELLCHECK_SHA256="4ea9ce683eb2a3350fb87940161b0c2c15e5d98dff3f410860401c9c9664c11a"
SHELLCHECK_BIN="shellcheck-v${SHELLCHECK_VERSION}/shellcheck"

# The same versions for Linux x86_64. Bump these checksums together with the ones above.
CHANGIE_LINUX_URL="https://github.com/miniscruff/changie/releases/download/v${CHANGIE_VERSION}/changie_${CHANGIE_VERSION}_linux_amd64.tar.gz"
CHANGIE_LINUX_SHA256="eab168c8287a6e91912e1c02e5260911232d945bfd3c89d8a0e1ace6bb7b6161"
SHELLCHECK_LINUX_URL="https://github.com/koalaman/shellcheck/releases/download/v${SHELLCHECK_VERSION}/shellcheck-v${SHELLCHECK_VERSION}.linux.x86_64.tar.xz"
SHELLCHECK_LINUX_SHA256="28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# fetch <url> <sha256> <dest-dir> <relative-binary>: leaves <dest-dir> populated or fails.
fetch() {
  local url="$1" sha="$2" dest="$3" rel="$4"
  # A subshell scopes the cleanup trap to this call; a RETURN trap would leak into later functions.
  (
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    curl --fail --silent --show-error --location --retry 3 --max-time 300 "$url" \
      --output "$work/archive"
    actual=$(shasum -a 256 "$work/archive" | cut -d' ' -f1)
    if [[ "$actual" != "$sha" ]]; then
      echo "checksum mismatch: expected $sha, got $actual" >&2
      exit 1
    fi
    mkdir -p "$work/out"
    case "$url" in
      *.tar.xz) tar -xJf "$work/archive" -C "$work/out" ;;
      *.tar.gz) tar -xzf "$work/archive" -C "$work/out" ;;
      *) unzip -q "$work/archive" -d "$work/out" ;;
    esac
    chmod +x "$work/out/$rel"
    rm -rf "$dest"
    mkdir -p "$(dirname "$dest")"
    mv "$work/out" "$dest"
  )
}

self_test() {
  local good
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  mkdir "$work/src"
  printf '#!/bin/sh\n' >"$work/src/tool"
  (cd "$work/src" && zip -q "$work/tool.zip" tool)
  good=$(shasum -a 256 "$work/tool.zip" | cut -d' ' -f1)
  if fetch "file://$work/tool.zip" "$(printf '0%.0s' {1..64})" "$work/bad" tool 2>/dev/null; then
    echo "self-test failed: a wrong checksum was accepted" >&2
    exit 1
  fi
  [[ ! -e "$work/bad" ]] || { echo "self-test failed: rejected archive was installed" >&2; exit 1; }
  fetch "file://$work/tool.zip" "$good" "$work/good" tool
  [[ -x "$work/good/tool" ]] || { echo "self-test failed: valid archive not installed" >&2; exit 1; }
  echo "tools.sh self-test ok"
}

tool="${1:?usage: tools.sh <sparkle|changie|shellcheck|--self-test>}"

if [[ "$tool" == "--self-test" ]]; then
  (self_test)
  exit 0
fi

platform="$(uname -s)-$(uname -m)"
case "$platform" in
  Darwin-arm64 | Linux-x86_64) ;;
  *)
    echo "tools.sh supports macOS arm64 and Linux x86_64 only" >&2
    exit 1
    ;;
esac

case "$tool" in
  sparkle | changie | shellcheck) ;;
  *)
    echo "unknown tool: $tool" >&2
    exit 1
    ;;
esac

upper=$(echo "$tool" | tr '[:lower:]' '[:upper:]')
version_var="${upper}_VERSION"
url_var="${upper}_URL"
sha_var="${upper}_SHA256"
bin_var="${upper}_BIN"
if [[ "$platform" == Linux-x86_64 ]]; then
  url_var="${upper}_LINUX_URL"
  sha_var="${upper}_LINUX_SHA256"
  [[ -n "${!url_var:-}" ]] || { echo "tools.sh has no Linux build of $tool" >&2; exit 1; }
fi
version="${!version_var}"
# A factory native step (FACTORY_SOCKET_DIR) runs on a copy of the tree, and a file written into it counts as a run that
# disagrees with the mini, which keeps the step off that host: its tools go to the step's own cache.
tools_dir="$root/.tools"
[[ -z "${FACTORY_SOCKET_DIR:-}" ]] || tools_dir="$XDG_CACHE_HOME/tools"
dest="$tools_dir/$tool-$version"
bin="$dest/${!bin_var}"

if [[ ! -x "$bin" ]]; then
  echo "fetching $tool $version" >&2
  fetch "${!url_var}" "${!sha_var}" "$dest" "${!bin_var}" >&2
fi
echo "$bin"
