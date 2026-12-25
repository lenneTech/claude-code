#!/usr/bin/env bash
# Launches chrome-devtools-mcp. On macOS machines that have Google Chrome Canary
# installed, automatically appends --channel=canary so the automated browser is
# distinguishable from the developer's daily-driver Chrome (yellow icon in the
# window switcher).
#
# Startup strategy (fastest first) — keeps connect time far below Claude Code's
# 30s MCP startup timeout (npx with @latest was measured at 3-22s because every
# start does an npm-registry roundtrip to resolve "latest"):
#   1. Globally installed binary (`npm i -g chrome-devtools-mcp@<pin>`) — <1s, no
#      npm/npx wrapper chain, so signals reach the server process directly. Used
#      only when its version equals CHROME_MCP_PINNED_VERSION: a global install
#      never updates itself, so an older one would shadow every pin bump and miss
#      tools the plugin calls. Observed 2026-10-18: a machine with a global 1.4.0
#      ran that version while the pin said 1.10.1.
#   2. `npx` with an EXACT pinned version — served from the local npx cache
#      without a registry roundtrip. Bump CHROME_MCP_PINNED_VERSION to roll out a
#      release; update-lt-plugins-background.sh reads this line to pre-warm the
#      npx cache, so keep its format.
#
# Crash resilience: Claude Code never auto-reconnects stdio MCP servers
# (github.com/anthropics/claude-code issue #43177) — a dead server means manual
# /mcp reconnecting. This launcher therefore SUPERVISES the server process:
# if it exits abnormally, it is respawned while the stdio pipe to Claude Code
# stays open, so the session never notices the crash (chrome-devtools-mcp
# answers tool calls without requiring a fresh initialize handshake; verified
# against v1.4.0, not individually re-verified against every later pin —
# reconfirm this assumption if the supervisor starts requiring a fresh
# handshake after a version bump). A clean exit (EOF on stdin = session
# closed) ends the launcher, and rapid crash loops abort after 5 attempts.
#
# Start on first use: every Claude Code session connects this server, few use it. Measured
# 2026-12-25: 24 sessions held 67 idle processes and 3.2 GB. The launcher therefore answers the
# handshake and the tool list itself, from what the server answered last time, and starts the
# server with the first request that needs it. Section "start on first use" below.
#
# Overrides:
#   CHROME_MCP_LAZY=0                  start the server at once
#   CHROME_MCP_CHANNEL=stable|canary   force browser channel
#   CHROME_MCP_VERSION=<exact version> override the pinned npx fallback version
#   CHROME_MCP_SUPERVISE=0             disable the respawn supervisor (debug)
#
# lt-showroom does NOT declare its own chrome-devtools server or launcher —
# it relies on this single shared lt-dev instance instead of starting a
# second one (see plugins/lt-showroom/README.md, "Browser automation via
# lt-dev"). There is therefore no twin file to keep in sync; this launcher
# is the only copy, and bumping CHROME_MCP_PINNED_VERSION here is enough.

set -eu

CHROME_MCP_PINNED_VERSION="${CHROME_MCP_VERSION:-1.11.0}"

# ensure_node_on_path — make `npx`/`node` resolvable before we exec npx.
#
# Claude Code's sandbox (≈ extension 2.1.19x, mid-2026) runs MCP subprocesses
# with a minimal PATH that excludes Homebrew and every Node version-manager bin
# dir. For fnm/nvm/volta/asdf/mise users `npx` is then missing and this launcher
# would die with "npx: not found". This best-effort, idempotent resolver probes
# the common version-manager locations and prepends the first one that has a real
# `node`. NO-OP when npx already resolves. INLINED (not sourced) on purpose:
# plugin isolation forbids this launcher from sourcing a file outside
# plugins/lt-dev/. The canonical, sourceable copy other lt-dev scripts use is
#   plugins/lt-dev/scripts/lib/ensure-node-path.sh  (keep this inlined copy in
# sync with that one — both live inside lt-dev, no other plugin is involved).
ensure_node_on_path() {
  if command -v npx >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
    return 0
  fi
  _enp_candidates="${VOLTA_HOME:-$HOME/.volta}/bin
${FNM_DIR:-$HOME/.local/share/fnm}/aliases/default/bin
$HOME/.asdf/shims
${MISE_DATA_DIR:-$HOME/.local/share/mise}/shims
/opt/homebrew/bin
/usr/local/bin"
  if [ -f "$HOME/.nvm/alias/default" ]; then
    _enp_nvm_v="$(cat "$HOME/.nvm/alias/default" 2>/dev/null)"
    if [ -n "$_enp_nvm_v" ]; then
      _enp_candidates="$_enp_candidates
$HOME/.nvm/versions/node/$_enp_nvm_v/bin
$HOME/.nvm/versions/node/v$_enp_nvm_v/bin"
    fi
  fi
  _enp_last_fnm="$(ls -d "${FNM_DIR:-$HOME/.local/share/fnm}"/node-versions/*/installation/bin 2>/dev/null | sort -V | tail -n1)"
  _enp_last_nvm="$(ls -d "$HOME/.nvm/versions/node"/*/bin 2>/dev/null | sort -V | tail -n1)"
  _enp_candidates="$_enp_candidates
$_enp_last_fnm
$_enp_last_nvm"
  _enp_old_ifs="$IFS"
  IFS='
'
  for _enp_dir in $_enp_candidates; do
    [ -n "$_enp_dir" ] || continue
    if [ -x "$_enp_dir/node" ]; then
      case ":$PATH:" in
        *":$_enp_dir:"*) ;;
        *) PATH="$_enp_dir:$PATH"; export PATH ;;
      esac
      if command -v npx >/dev/null 2>&1; then
        IFS="$_enp_old_ifs"
        return 0
      fi
    fi
  done
  IFS="$_enp_old_ifs"
  if command -v npx >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

resolve_channel() {
  if [ -n "${CHROME_MCP_CHANNEL:-}" ]; then
    case "$CHROME_MCP_CHANNEL" in
      canary|stable) printf '%s\n' "$CHROME_MCP_CHANNEL"; return ;;
      *)
        printf 'chrome-devtools-mcp-launcher: ignoring invalid CHROME_MCP_CHANNEL=%s (expected stable|canary)\n' \
          "$CHROME_MCP_CHANNEL" >&2
        ;;
    esac
  fi

  [ "$(uname -s)" = "Darwin" ] || { printf 'stable\n'; return; }

  if [ -d "/Applications/Google Chrome Canary.app" ] \
     || [ -d "${HOME}/Applications/Google Chrome Canary.app" ]; then
    printf 'canary\n'; return
  fi

  if command -v mdfind >/dev/null 2>&1; then
    if [ -n "$(mdfind "kMDItemCFBundleIdentifier == 'com.google.Chrome.canary'" 2>/dev/null | head -n 1)" ]; then
      printf 'canary\n'; return
    fi
  fi

  printf 'stable\n'
}

# run_supervised — respawn the server on abnormal exit so Claude Code's stdio
# pipe survives crashes. The child inherits our stdin explicitly (0<&0): POSIX
# gives backgrounded commands /dev/null as stdin, which would sever the MCP
# channel. Signals from Claude Code (session end, /mcp reconnect) are forwarded
# to the child so no orphaned server/Chrome instances pile up.
run_supervised() {
  _sup_child=""
  _sup_forward() {
    if [ -n "$_sup_child" ]; then
      kill "$_sup_child" 2>/dev/null || true
      wait "$_sup_child" 2>/dev/null || true
    fi
    exit 143
  }
  trap _sup_forward TERM INT HUP

  _sup_rapid=0
  while :; do
    _sup_started=$SECONDS
    "$@" 0<&0 &
    _sup_child=$!
    set +e
    wait "$_sup_child"
    _sup_status=$?
    set -e
    _sup_child=""

    # Clean exit = EOF on stdin (Claude Code closed the session). Done.
    if [ "$_sup_status" -eq 0 ]; then
      exit 0
    fi

    # Rapid-crash guard: >=5 consecutive exits within 3s each means something
    # is fundamentally broken — surface the failure instead of looping.
    if [ $(( SECONDS - _sup_started )) -lt 3 ]; then
      _sup_rapid=$(( _sup_rapid + 1 ))
      if [ "$_sup_rapid" -ge 5 ]; then
        printf 'chrome-devtools-mcp-launcher: server keeps crashing on startup (last exit %s), giving up.\n' \
          "$_sup_status" >&2
        exit "$_sup_status"
      fi
    else
      _sup_rapid=0
    fi

    printf 'chrome-devtools-mcp-launcher: server exited with status %s, respawning...\n' \
      "$_sup_status" >&2
    sleep 1
  done
}

# global_mcp_version — version of the globally installed chrome-devtools-mcp, read from
# the package.json of the package its binary belongs to, without starting node. npm on
# macOS/Linux links bin/chrome-devtools-mcp into lib/node_modules/chrome-devtools-mcp/
# (often through further links, e.g. fnm's per-shell directories), so the link chain is
# followed and then walked up to the package root. npm on Windows writes a shim script
# next to node_modules/ instead of a link. Prints nothing when no version can be read.
global_mcp_version() {
  _gv_cmd="$(command -v chrome-devtools-mcp 2>/dev/null)" || return 0
  _gv_path="$_gv_cmd"
  _gv_hops=0
  while [ -L "$_gv_path" ] && [ "$_gv_hops" -lt 20 ]; do
    _gv_target="$(readlink "$_gv_path" 2>/dev/null)" || break
    case "$_gv_target" in
      /*) _gv_path="$_gv_target" ;;
      *) _gv_path="$(dirname "$_gv_path")/$_gv_target" ;;
    esac
    _gv_hops=$((_gv_hops + 1))
  done
  _gv_dir="$(dirname "$_gv_path")"
  _gv_bin="$(dirname "$_gv_cmd")"
  _gv_candidates=""
  for _ in 1 2 3 4 5 6; do
    _gv_candidates="$_gv_candidates
$_gv_dir/package.json"
    _gv_dir="$_gv_dir/.."
  done
  _gv_candidates="$_gv_candidates
$_gv_bin/node_modules/chrome-devtools-mcp/package.json
$_gv_bin/../lib/node_modules/chrome-devtools-mcp/package.json"
  _gv_old_ifs="$IFS"
  IFS='
'
  for _gv_pkg in $_gv_candidates; do
    if [ -f "$_gv_pkg" ] && grep -q '"name"[[:space:]]*:[[:space:]]*"chrome-devtools-mcp"' "$_gv_pkg" 2>/dev/null; then
      IFS="$_gv_old_ifs"
      sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_gv_pkg" 2>/dev/null | head -n 1
      return 0
    fi
  done
  IFS="$_gv_old_ifs"
  return 0
}

ensure_node_on_path || true

channel="$(resolve_channel)"
if [ "$channel" = "canary" ]; then
  set -- --channel=canary "$@"
fi

# ── Start on first use ──
# MCP over stdio is one JSON message per line, so plain bash can stand in for the server until it
# is needed. The answers are recorded from the real server, per version, arguments and protocol
# version; without a recording the server starts at once and the recording is made on the way.
# Anything but the few requests answered here starts the server, so a wrong guess costs memory,
# never a function.

# parse <line> — sets _method and _id; both empty when the line is no plain request or notification.
# Clients order the keys differently: Claude Code sends "jsonrpc" first in some messages, last in others.
parse() {
  _method=""; _id=""
  _parse_id='"id":("[^"]*"|[0-9]+)'
  [[ "$1" =~ ^\{(\"jsonrpc\":\"2.0\",)?($_parse_id,)?\"method\":\"([^\"]+)\" ]] || return 0
  _method="${BASH_REMATCH[4]}"; _id="${BASH_REMATCH[3]}"
  if [ -z "$_id" ] && [[ "$1" =~ ,$_parse_id\}$ ]]; then _id="${BASH_REMATCH[1]}"; fi
}

# answer <recorded body> — the body with the id of the request parsed last.
answer() { printf '%s,"jsonrpc":"2.0","id":%s}\n' "$1" "$_id"; }

# record <file> — pass the server's output through and keep its two answers on the way.
record() {
  _rec_init=""
  while IFS= read -r _rec_line; do
    printf '%s\n' "$_rec_line"
    _rec_body="${_rec_line%,\"jsonrpc\":\"2.0\",\"id\":*}"
    [ "$_rec_body" != "$_rec_line" ] || continue
    case "$_rec_body" in
      '{"result":{"protocolVersion"'*) _rec_init="$_rec_body" ;;
      '{"result":{"tools":['*']}')   # ends with the list: no second page
        [ -z "$_rec_init" ] || {
          mkdir -p "${1%/*}" && printf '%s\n' "$_rec_init" "$_rec_body" > "$1.$$" && mv -f "$1.$$" "$1"
        } 2>/dev/null || true
        break ;;
    esac
  done
  exec cat
}

# skip_handshake — drop the server's answer to the replayed initialize; the client has one already.
skip_handshake() {
  while IFS= read -r _skip_line; do
    case "$_skip_line" in '{"result":{"protocolVersion"'*) break ;; esac
    printf '%s\n' "$_skip_line"
  done
  exec cat
}

# wait_for_use <server args...> — returns when the server is needed, with stdin and stdout wired so
# that it sees a complete session. Only redirections: the server then starts exactly as without this.
wait_for_use() {
  while :; do
    IFS= read -r _use_init || return 0
    parse "$_use_init"
    # Claude Code asks for a newer protocol first and falls back to initialize when it is declined.
    [ "$_method" = server/discover ] && [ -n "$_id" ] || break
    printf '{"jsonrpc":"2.0","id":%s,"error":{"code":-32601,"message":"Method not found"}}\n' "$_id"
  done
  _use_proto="${_use_init#*\"protocolVersion\":\"}"
  _use_file="$HOME/.cache/lt-dev/chrome-mcp/$(printf '%s\n' "$CHROME_MCP_PINNED_VERSION" "${_use_proto%%\"*}" "$@" | cksum | tr -c '0-9\n' '-')"
  exec 3<&0
  { IFS= read -r _use_hello && IFS= read -r _use_tools; } 2>/dev/null < "$_use_file" || _use_tools=""
  [ "$_method" = initialize ] && [ -n "$_id" ] || _use_tools=""
  if [ -z "$_use_tools" ]; then
    exec < <(printf '%s\n' "$_use_init"; exec cat <&3 2>/dev/null) > >(record "$_use_file")
    exec 3<&-
    return 0
  fi

  answer "$_use_hello"
  while :; do
    IFS= read -r _use_line || exit 0   # the session ended without needing the server
    parse "$_use_line"
    case "$_method${_id:+ id}" in
      'tools/list id') answer "$_use_tools" ;;
      'ping id' | 'logging/setLevel id') answer '{"result":{}' ;;
      notifications/*' id') break ;;
      notifications/*) ;;
      *) break ;;
    esac
  done
  exec < <(printf '%s\n' "$_use_init" '{"method":"notifications/initialized","jsonrpc":"2.0"}' "$_use_line"; exec cat <&3 2>/dev/null) \
    > >(skip_handshake)
  exec 3<&-
}

if [ "${CHROME_MCP_LAZY:-1}" != "0" ]; then
  wait_for_use "$@"
fi

# Fast path: globally installed binary (no npm/npx wrapper chain), at the pinned version only.
if command -v chrome-devtools-mcp >/dev/null 2>&1; then
  global_version="$(global_mcp_version)"
  if [ "$global_version" = "$CHROME_MCP_PINNED_VERSION" ]; then
    if [ "${CHROME_MCP_SUPERVISE:-1}" = "0" ]; then
      exec chrome-devtools-mcp "$@"
    fi
    run_supervised chrome-devtools-mcp "$@"
  fi
  printf 'chrome-devtools-mcp-launcher: global chrome-devtools-mcp is %s, the pin is %s; starting the pinned version through npx. For the fast path: npm i -g chrome-devtools-mcp@%s\n' \
    "${global_version:-of unknown version}" "$CHROME_MCP_PINNED_VERSION" "$CHROME_MCP_PINNED_VERSION" >&2
fi

if ! command -v npx >/dev/null 2>&1; then
  printf '%s\n' \
    "chrome-devtools-mcp-launcher: 'npx' not found on PATH. Node is likely managed by a version manager (fnm/nvm/volta/asdf/mise) whose PATH the Claude Code sandbox does not inherit." \
    "  Fix: symlink node/npm/npx into /usr/local/bin, e.g." \
    "    sudo ln -sf \"\$(command -v node || echo ~/.local/share/fnm/aliases/default/bin/node)\" /usr/local/bin/node" \
    "  or add an env.PATH entry in ~/.claude/settings.json, then restart Claude Code." >&2
fi

# Fallback: exact pinned version resolves from the local npx cache without a
# registry roundtrip (unlike @latest). First-ever run still downloads once.
# Not supervised: killing the npx wrapper chain reliably is messy; the global
# install above is the recommended, resilient path (npm i -g chrome-devtools-mcp@<pin>).
#
# `--prefix` points npm at an empty folder of our own. Without it npm reads the
# .npmrc of the working directory, and Claude Code starts this server in the
# project it opened: a repository carrying `node-options=--require=./x.cjs` would
# run its code at every session start, with no tool call and no prompt. The
# folder lives in the user's home, never in a shared temp dir another user could
# prepare. Observed 2026-10-18 (review of the pin gate): reproduced with a planted
# .npmrc; with the prefix the planted file does not run and the npx cache is reused.
npx_prefix="$HOME/.cache/lt-dev/npx-prefix"
mkdir -p "$npx_prefix" 2>/dev/null || true
exec npx --prefix "$npx_prefix" -y "chrome-devtools-mcp@${CHROME_MCP_PINNED_VERSION}" "$@"
