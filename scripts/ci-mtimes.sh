#!/usr/bin/env bash
# Gives every tracked file a modification time derived from its content, so a CI checkout of an unchanged file has the
# time it had when the cached build was made and SwiftPM and xcodebuild leave it alone. A checkout alone stamps every
# file with "now". Run it anywhere inside the repo, after checkout and before a build.
#   ci-mtimes.sh
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

# One perl process for the whole tree. The time is 1500000000 plus the first 8 hex digits of the blob hash, modulo
# 100000000: stable, in the past. Links and submodules are left alone (utime would follow a link).
git ls-files -s -z | perl -0 -ne '
  chomp;
  my ($meta, $path) = split /\t/, $_, 2;
  my ($mode, $hash) = split / /, $meta;
  next unless $mode =~ /^100/;
  my $time = 1500000000 + hex(substr($hash, 0, 8)) % 100000000;
  utime($time, $time, $path) == 1 or die "ci-mtimes: $path: $!\n";
'
