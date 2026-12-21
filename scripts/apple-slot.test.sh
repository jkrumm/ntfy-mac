#!/usr/bin/env bash
# Test of scripts/apple-slot.sh's lock-wait log: a stand-in `factory` on PATH, a temp lock and log per case.
set -uo pipefail

SLOT="$(cd "$(dirname "$0")" && pwd)/apple-slot.sh"
tmp="$(mktemp -d)"
holder=""
trap '[ -n "$holder" ] && { touch "$tmp/release"; kill "$holder"; wait "$holder"; } 2>/dev/null; rm -rf "$tmp"' EXIT
failures=0

mkdir -p "$tmp/bin"
cat > "$tmp/bin/factory" <<'EOF'
#!/usr/bin/env bash
# stand-in for `factory slot run --name <n> -- <cmd...>`: runs the command after --
while [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done
shift
exec "$@"
EOF
chmod +x "$tmp/bin/factory"

run_slot() { # <lock> <wait-seconds>
  rm -f "$tmp/log"
  PATH="$tmp/bin:$PATH" APPLE_LOCK="$1" APPLE_LOCK_WAIT="$2" APPLE_WAIT_LOG="$tmp/log" bash "$SLOT" true
}
count() { grep -cE "$1" "$tmp/log" 2>/dev/null || true; }
verdict() { # <name> <1|0 ok>
  if [ "$2" = 1 ]; then echo "ok   $1"; else echo "FAIL $1"; failures=$((failures + 1)); fi
}

# (a) a free lock: runs the command, one queued line, one waited line (0s; 1s if the second ticks over)
rc=0; run_slot "$tmp/free.lock" 5 || rc=$?
queued=$(count ' pid=[0-9]+ queued$')
waited=$(count ' pid=[0-9]+ waited=[0-9]+s$')
lines=$(count '')
ok_a=0; [ "$rc" = 0 ] && [ "$queued" = 1 ] && [ "$waited" = 1 ] && [ "$lines" = 2 ] && ok_a=1
verdict "free lock: queued and waited lines" "$ok_a"

# (b) a held lock and a 1 s wait: exit 75, the queued line, no waited line
lock="$tmp/held.lock"; ready="$tmp/ready"; release="$tmp/release"
# the holder keeps the lock until the test releases it (or 60 s pass), so the 1 s wait always times out: no timing race
lockf "$lock" sh -c 'touch "$1"; i=0; while [ ! -e "$2" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done' sh "$ready" "$release" &
holder=$!
for _ in $(seq 600); do [ -e "$ready" ] && break; sleep 0.1; done
rc=0; run_slot "$lock" 1 || rc=$?
queued=$(count ' pid=[0-9]+ queued$')
waited=$(count ' waited=')
ok_b=0; [ "$rc" = 75 ] && [ "$queued" = 1 ] && [ "$waited" = 0 ] && ok_b=1
verdict "held lock: exit 75, queued and no waited line" "$ok_b"

exit $((failures > 0))
