#!/bin/bash
# Tests for scripts/chrome-devtools-mcp-launcher.sh: the global chrome-devtools-mcp binary
# is used only at the pinned version, read from its package.json without starting node, in
# the layouts npm writes (a link chain on macOS/Linux, a shim beside node_modules/ on
# Windows). Anything else starts the pinned version through npx.
# Observed 2026-10-18: a machine with a global 1.4.0 ran that version while the pin said 1.10.1.
#
# Run: bash scripts/__tests__/chrome-devtools-mcp-launcher.test.sh

set -u

LAUNCHER="$(cd "$(dirname "$0")/.." && pwd)/chrome-devtools-mcp-launcher.sh"
PIN=$(sed -n 's/^CHROME_MCP_PINNED_VERSION="\${CHROME_MCP_VERSION:-\([^}]*\)}"$/\1/p' "$LAUNCHER")

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

# A stand-in prints which binary ran and with which arguments, then exits.
stub() { printf '#!/bin/bash\necho "%s $*"\n' "$2" > "$1"; chmod +x "$1"; }
pkg() { mkdir -p "$1"; printf '{\n  "name": "chrome-devtools-mcp",\n  "version": "%s",\n  "bin": {}\n}\n' "$2" > "$1/package.json"; }

# $1 = case dir (its bin/ goes first on PATH), extra env assignments follow.
run_launcher() {
  local dir="$1"; shift
  mkdir -p "$dir/tools"
  stub "$dir/tools/npx" NPX
  stub "$dir/tools/node" NODE
  env "$@" HOME="$TMP_ROOT/home" CHROME_MCP_CHANNEL=stable CHROME_MCP_SUPERVISE=0 \
    PATH="$dir/bin:$dir/tools:/usr/bin:/bin" bash "$LAUNCHER" 2>"$dir/stderr" < /dev/null
}

# npm on macOS/Linux: bin/chrome-devtools-mcp -> ../lib/node_modules/<pkg>/build/src/bin/<file>.js
unix_layout() {
  local root="$1" version="$2" pkgdir="$1/lib/node_modules/chrome-devtools-mcp"
  pkg "$pkgdir" "$version"
  mkdir -p "$pkgdir/build/src/bin" "$root/bin"
  stub "$pkgdir/build/src/bin/chrome-devtools-mcp.js" GLOBAL
  ln -s ../lib/node_modules/chrome-devtools-mcp/build/src/bin/chrome-devtools-mcp.js "$root/bin/chrome-devtools-mcp"
}

echo "pinned version: $PIN"

# npx always gets a prefix of its own in the user's home: without it npm reads the
# working directory's .npmrc, and the server starts in the project Claude Code opened,
# so `node-options=--require=./x.cjs` in a repository would run its code (2026-10-18).
NPX_PREFIX="$TMP_ROOT/home/.cache/lt-dev/npx-prefix"
NPX_START="NPX --prefix $NPX_PREFIX -y chrome-devtools-mcp@$PIN"

echo "global install at the pin (link chain)"
unix_layout "$TMP_ROOT/a" "$PIN"
out=$(run_launcher "$TMP_ROOT/a")
case "$out" in GLOBAL*) pass "the global binary runs" ;; *) fail "the global binary runs (got: $out)" ;; esac

echo "global install behind a linked directory (fnm per-shell bin)"
unix_layout "$TMP_ROOT/real" "$PIN"
mkdir -p "$TMP_ROOT/b"
ln -s "$TMP_ROOT/real/bin" "$TMP_ROOT/b/bin"
# Git Bash on Windows copies instead of linking unless the runner allows native symlinks, and
# a copied bin/ has no lib/ beside it. Observed 2026-10-18: windows-latest passed this case on
# one run of a commit and failed it on the next. The case is about a link, so it needs one.
if [ -L "$TMP_ROOT/b/bin" ]; then
  out=$(run_launcher "$TMP_ROOT/b")
  case "$out" in GLOBAL*) pass "the global binary runs" ;; *) fail "the global binary runs (got: $out)" ;; esac
else
  echo "  - skipped: ln -s made a copy here, not a link"
fi

echo "older global install"
unix_layout "$TMP_ROOT/c" "1.4.0"
out=$(run_launcher "$TMP_ROOT/c")
case "$out" in "$NPX_START"*) pass "the pinned version starts through npx" ;; *) fail "the pinned version starts through npx (got: $out)" ;; esac
grep -q "is 1.4.0, the pin is $PIN" "$TMP_ROOT/c/stderr" && pass "stderr names both versions" || fail "stderr names both versions: $(cat "$TMP_ROOT/c/stderr")"
out=$(run_launcher "$TMP_ROOT/c" CHROME_MCP_VERSION=1.4.0)
case "$out" in GLOBAL*) pass "CHROME_MCP_VERSION moves the pin to the global version" ;; *) fail "CHROME_MCP_VERSION moves the pin (got: $out)" ;; esac

echo "npm on Windows: shim script beside node_modules/"
mkdir -p "$TMP_ROOT/d/bin"
pkg "$TMP_ROOT/d/bin/node_modules/chrome-devtools-mcp" "$PIN"
stub "$TMP_ROOT/d/bin/chrome-devtools-mcp" GLOBAL
out=$(run_launcher "$TMP_ROOT/d")
case "$out" in GLOBAL*) pass "the global binary runs" ;; *) fail "the global binary runs (got: $out)" ;; esac

echo "global binary without a readable version"
mkdir -p "$TMP_ROOT/e/bin"
stub "$TMP_ROOT/e/bin/chrome-devtools-mcp" GLOBAL
out=$(run_launcher "$TMP_ROOT/e")
case "$out" in "$NPX_START"*) pass "the pinned version starts through npx" ;; *) fail "the pinned version starts through npx (got: $out)" ;; esac

echo "no global install"
mkdir -p "$TMP_ROOT/f/bin"
out=$(run_launcher "$TMP_ROOT/f")
case "$out" in "$NPX_START"*) pass "the pinned version starts through npx" ;; *) fail "the pinned version starts through npx (got: $out)" ;; esac
[ -s "$TMP_ROOT/f/stderr" ] && fail "no version notice without a global install" || pass "no version notice without a global install"
[ -d "$NPX_PREFIX" ] && pass "the npx prefix folder exists in the user's home" || fail "the npx prefix folder exists in the user's home"
[ -z "$(ls -A "$NPX_PREFIX" 2>/dev/null)" ] && pass "the npx prefix folder stays empty (no project config inside)" || fail "the npx prefix folder stays empty"

echo "start on first use"
# A stand-in MCP server: logs its start and every line it gets, asks for the roots before it answers, like the real one.
Z="$TMP_ROOT/z"; unix_layout "$Z" "$PIN"; mkdir -p "$Z/tools"; stub "$Z/tools/npx" NPX; stub "$Z/tools/node" NODE
cat > "$Z/lib/node_modules/chrome-devtools-mcp/build/src/bin/chrome-devtools-mcp.js" <<'S'
#!/bin/bash
echo "start $*" >> "$SRV_LOG"
while IFS= read -r l; do
  echo "$l" >> "$SRV_LOG"; id="${l##*\"id\":}"; id="${id%\}}"
  case "$l" in
    *'"method":"initialize"'*) echo '{"method":"roots/list","jsonrpc":"2.0","id":0}'; echo '{"result":{"protocolVersion":"P1","capabilities":{"tools":{}}},"jsonrpc":"2.0","id":'"$id}" ;;
    *'"method":"tools/list"'*) echo '{"result":{"tools":[{"name":"click"}]},"jsonrpc":"2.0","id":'"$id}" ;;
    *'"method":"tools/call"'*) echo '{"result":{"content":["done"]},"jsonrpc":"2.0","id":'"$id}"; [ -z "${SRV_DIES:-}" ] || exit 7 ;;
  esac
done
S
# Git Bash on Windows copied the stand-in instead of linking it, so link (or copy) the new one.
ln -sf ../lib/node_modules/chrome-devtools-mcp/build/src/bin/chrome-devtools-mcp.js "$Z/bin/chrome-devtools-mcp"
INIT='{"method":"initialize","params":{"protocolVersion":"P1","clientInfo":{"name":"c"}},"jsonrpc":"2.0","id":0}'
READY='{"method":"notifications/initialized","jsonrpc":"2.0"}'
LIST='{"method":"tools/list","jsonrpc":"2.0","id":1}'
CALL='{"method":"tools/call","params":{"name":"click","arguments":{"value":"\"method\":\"tools/list\" ü"}},"jsonrpc":"2.0","id":2}'
# session <env...> -- <line>... : a client that sends the lines and leaves; the answers go to stdout.
session() {
  local e=(); while [ "$1" != -- ]; do e+=("$1"); shift; done; shift
  : > "$Z/log"
  { for l in "$@"; do printf '%s\n' "$l"; done; sleep 1; } |
    env ${e[@]+"${e[@]}"} SRV_LOG="$Z/log" HOME="$Z/home" CHROME_MCP_CHANNEL=stable CHROME_MCP_SUPERVISE=0 PATH="$Z/bin:$Z/tools:/usr/bin:/bin" bash "$LAUNCHER" --isolated 2>"$Z/err"
}
has() { case "$2" in *"$1"*) pass "$3" ;; *) fail "$3 (got: $2)" ;; esac; }
started() { grep -c '^start' "$Z/log"; }
TOOLS='{"result":{"tools":[{"name":"click"}]},"jsonrpc":"2.0","id":'

out=$(session -- "$INIT" "$READY" "$LIST")
has "$TOOLS"1} "$out" "the first session gets its answers from the server"
[ "$(started)" = 1 ] && pass "which it starts right away, to learn them" || fail "which it starts right away, to learn them"
out=$(session -- "$INIT" "$READY" "$LIST" '{"method":"ping","jsonrpc":"2.0","id":"p-1"}')
has '"protocolVersion":"P1"' "$out" "later sessions connect"
has "$TOOLS"1} "$out" "and list the tools"
has '{"result":{},"jsonrpc":"2.0","id":"p-1"}' "$out" "and answer a ping"
[ "$(started)" = 0 ] && pass "without starting the server" || fail "without starting the server"
out=$(session -- "$INIT" "$READY" "$LIST" "$CALL" "${CALL%2\}}3}")
[ "$(started)" = 1 ] && pass "the first tool call starts it once" || fail "the first tool call starts it once ($(started))"
has '{"result":{"content":["done"]},"jsonrpc":"2.0","id":2}' "$out" "and gets its answer"
has '"id":3}' "$out" "as do the calls after it"
[ "$(printf '%s\n' "$out" | grep -c protocolVersion)" = 1 ] && pass "the client sees one handshake, not two" || fail "the client sees one handshake, not two"
has '"method":"roots/list"' "$out" "a request of the server reaches the client"
[ "$(sed -n 2,4p "$Z/log")" = "$INIT
$READY
$CALL" ] && pass "the server gets handshake and call unchanged" || fail "the server gets handshake and call unchanged: $(cat "$Z/log")"
session -- "${INIT/P1/P2}" "$READY" "$LIST" >/dev/null
[ "$(started)" = 1 ] && pass "another protocol version asks the server again" || fail "another protocol version asks the server again"
session -- "$INIT" '{"method":"tools/unknown","jsonrpc":"2.0","id":5}' >/dev/null
[ "$(started)" = 1 ] && pass "a request it does not know starts the server" || fail "a request it does not know starts the server"
# The lines Claude Code 2.1.358 really sends: a probe for the newer protocol first, and another key order.
# Without an answer to the probe the server started in every session (2026-12-25).
PROBE='{"jsonrpc":"2.0","id":"server-discover-probe-1","method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}'
READY2='{"jsonrpc":"2.0","method":"notifications/initialized"}'
out=$(session -- "$PROBE" "$INIT" "$READY2" "$LIST")
has '"id":"server-discover-probe-1","error":{"code":-32601' "$out" "the protocol probe is declined, as the server does"
has "$TOOLS"1} "$out" "then the session connects"
[ "$(started)" = 0 ] && pass "still without starting the server" || fail "still without starting the server"
out=$(session -- "$PROBE" "$INIT" "$READY2" "$LIST" "$CALL")
has '"id":2}' "$out" "and its first tool call works"
[ "$(sed -n 2p "$Z/log")" = "$INIT" ] && pass "the server never sees the probe" || fail "the server never sees the probe"
rm -rf "$Z/home/.cache/lt-dev/chrome-mcp"; session -- "$PROBE" "$INIT" "$READY2" "$LIST" >/dev/null
session -- "$PROBE" "$INIT" "$READY2" "$LIST" >/dev/null
[ "$(started)" = 0 ] && pass "a recording made after a probe is found again" || fail "a recording made after a probe is found again"
session CHROME_MCP_LAZY=0 -- "$INIT" >/dev/null
[ "$(started)" = 1 ] && pass "CHROME_MCP_LAZY=0 starts it at once" || fail "CHROME_MCP_LAZY=0 starts it at once"
t0=$SECONDS
{ printf '%s\n' "$INIT" "$READY" "$CALL"; exec sleep 20; } > >(SRV_DIES=1 SRV_LOG="$Z/log" HOME="$Z/home" CHROME_MCP_CHANNEL=stable CHROME_MCP_SUPERVISE=0 PATH="$Z/bin:$Z/tools:/usr/bin:/bin" bash "$LAUNCHER" --isolated >/dev/null 2>&1; echo $? > "$Z/rc") &
feeder=$!
for _ in $(seq 100); do [ -s "$Z/rc" ] && break; sleep 0.1; done
[ "$(cat "$Z/rc" 2>/dev/null)" = 7 ] && [ $((SECONDS - t0)) -lt 15 ] && pass "a server that dies ends the launcher, so the client notices" || fail "a server that dies ends the launcher (rc $(cat "$Z/rc" 2>/dev/null))"
kill "$feeder" 2>/dev/null; wait "$feeder" 2>/dev/null

echo ""
echo "─────────────────────────────────────────"
echo "Total: $((PASS + FAIL)) | Passed: $PASS | Failed: $FAIL"
[ "$FAIL" -gt 0 ] && exit 1 || exit 0
