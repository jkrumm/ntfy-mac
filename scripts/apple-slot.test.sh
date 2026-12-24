#!/usr/bin/env bash
# Test of scripts/apple-slot.sh's slot-wait log: a stand-in `factory` on PATH, a temp log per case.
set -uo pipefail

SLOT="$(cd "$(dirname "$0")" && pwd)/apple-slot.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

mkdir -p "$tmp/bin"
cat > "$tmp/bin/factory" <<'EOF'
#!/usr/bin/env bash
# stand-in for `factory slot run --name <n> -- <cmd...>`: notes the name, then runs the command, or gives up like a full queue
echo "$4" > "$STUB_NAME"
[ -z "${STUB_FULL:-}" ] || exit 75
shift 4
exec "$@"
EOF
chmod +x "$tmp/bin/factory"

run_slot() { # [VAR=value…]
  rm -f "$tmp/log" "$tmp/name"
  env PATH="$tmp/bin:$PATH" STUB_NAME="$tmp/name" APPLE_WAIT_LOG="$tmp/log" "$@" bash "$SLOT" echo ran > "$tmp/out" 2>/dev/null
}
count() { grep -cE "$1" "$tmp/log" 2>/dev/null || true; }
verdict() { # <name> <1|0 ok>
  if [ "$2" = 1 ]; then echo "ok   $1"; else echo "FAIL $1"; failures=$((failures + 1)); fi
}

# (a) a free slot: runs the command in the apple class, one queued line, one waited line (0s; 1s if the second ticks over)
rc=0; run_slot || rc=$?
queued=$(count ' pid=[0-9]+ queued$')
waited=$(count ' pid=[0-9]+ waited=[0-9]+s$')
lines=$(count '')
ok_a=0; [ "$rc" = 0 ] && [ "$(cat "$tmp/out")" = ran ] && [ "$(cat "$tmp/name")" = ntfy-mac-apple ] &&
  [ "$queued" = 1 ] && [ "$waited" = 1 ] && [ "$lines" = 2 ] && ok_a=1
verdict "free slot: apple step, queued and waited lines" "$ok_a"

# (b) no slot within the wait: exit 75, nothing ran, the queued line, no waited line
rc=0; run_slot STUB_FULL=1 || rc=$?
queued=$(count ' pid=[0-9]+ queued$')
waited=$(count ' waited=')
ok_b=0; [ "$rc" = 75 ] && [ ! -s "$tmp/out" ] && [ "$queued" = 1 ] && [ "$waited" = 0 ] && ok_b=1
verdict "no slot: exit 75, queued and no waited line" "$ok_b"

# (c) no factory (CI, the MacBook): the bare command, no log
rm -f "$tmp/log"
rc=0; out=$(env PATH=/usr/bin:/bin APPLE_WAIT_LOG="$tmp/log" bash "$SLOT" echo ran) || rc=$?
ok_c=0; [ "$rc" = 0 ] && [ "$out" = ran ] && [ ! -e "$tmp/log" ] && ok_c=1
verdict "no factory: bare command" "$ok_c"

# (d) a step name not ending in -apple gets no apple class: every name the Makefile passes must end in it
names=$(grep -oE 'APPLE_SLOT_NAME=[^ ]+' "$(dirname "$SLOT")/../Makefile" | cut -d= -f2)
ok_d=0; [ -n "$names" ] && ! grep -qv -- '-apple$' <<<"$names" && ok_d=1
verdict "Makefile step names end in -apple" "$ok_d"

exit $((failures > 0))
