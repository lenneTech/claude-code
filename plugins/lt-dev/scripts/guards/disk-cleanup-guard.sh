#!/usr/bin/env bash
# disk-cleanup-guard — the unattended part of the disk cleanup: audit, pick, clean.
#
# Runs daily as a LaunchAgent, but only after the user asked for it by name
# (`disk-guards.sh install disk-cleanup-guard`). Nobody confirms what it deletes, so it takes only
# what a command brings back unchanged. disk-audit.sh finds the items, the lists below name the
# kinds, and disk-clean.sh --unattended holds its own allowlist and re-checks every item.
#
#   always         node_modules of projects untouched for 90 days, or 14 days in a linked git
#                  worktree, when a lockfile exists, git tracks nothing in it and no file was edited
#                  after the install; Playwright browsers no install uses
#   below LOW_GB   also npm/yarn/bun cache, Docker build cache, unused registry images, Xcode
#                  derived data; at most every LOW_DAYS, because all of it costs time to rebuild
#
# Never, on purpose: Docker volumes, anonymous ones included (they can hold a database), stopped
# containers, local images, build output (an old project may no longer build), simulators and
# device support (app data, symbols of an iOS version no device runs any more), project folders,
# worktrees, downloads and personal files. The audit lists them; the user decides. The pnpm
# store, the MongoDB log and the weekly image cleanup have guards of their own.
#
# Usage: disk-cleanup-guard.sh [--dry-run]
# Env:   LT_DISK_GUARD_LOW_GB (80), LT_DISK_GUARD_LOW_DAYS (3), LT_DISK_GUARD_MIN_MB (50),
#        LT_DISK_CODE_ROOT (~/code)

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib/disk-common.sh"
. "$HERE/lib/ensure-node-path.sh"
# launchd starts with a bare PATH; Docker Desktop links its CLI into one of these.
export PATH="${LT_DISK_GUARD_PATH:-$HOME/.docker/bin:/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin:/usr/sbin:/sbin}"
ensure_node_on_path >/dev/null 2>&1 || true

LOW_GB="${LT_DISK_GUARD_LOW_GB:-80}"
LOW_DAYS="${LT_DISK_GUARD_LOW_DAYS:-3}"
STAMP="$HOME/.local/state/lt-dev/disk-cleanup-guard.last-low"
LOG="$HOME/Library/Logs/lt-dev-disk-cleanup-guard.log"

dry_run=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

log() {
  local line; line="$(date '+%Y-%m-%d %H:%M:%S') $*"
  echo "$line"
  [ "$dry_run" = 1 ] && return 0
  mkdir -p "$(dirname "$LOG")"; echo "$line" >> "$LOG"
  if [ "$(wc -l < "$LOG" | tr -d ' ')" -gt 1000 ]; then tail -n 600 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"; fi
}

before=$(free_mb); low=0
if [ "$before" -lt $((LOW_GB * 1024)) ]; then
  low=1
  if [ -f "$STAMP" ] && [ $(( ($(date +%s) - $(mtime_of "$STAMP")) / 86400 )) -lt "$LOW_DAYS" ]; then low=0; fi
fi

ids=()
while IFS=$'\t' read -r id class _; do
  [ "$class" = regenerable ] || continue
  case "$id" in
    node-modules:*|playwright-browser:*) ids+=("$id") ;;
    npm-cache)
      # An npm install reads the cache while it runs.
      [ "$low" = 1 ] && ! ps -Ao command= 2>/dev/null | awk '/(^|[\/ ])npm(-cli\.js)? (install|ci|i|update)( |$)/ { f = 1 } END { exit !f }' && ids+=("$id") ;;
    yarn-cache|bun-cache|docker-build-cache|docker-images|xcode-derived-data)
      [ "$low" = 1 ] && ids+=("$id") ;;
  esac
done < <(bash "$HERE/disk-audit.sh" --auto --no-large-files --min-mb "${LT_DISK_GUARD_MIN_MB:-50}")

if [ ${#ids[@]} -eq 0 ]; then log "free ${before} MB — nothing to do"; exit 0; fi

if [ "$dry_run" = 1 ]; then
  log "free ${before} MB, low-space step: $low"
  bash "$HERE/disk-clean.sh" --unattended --dry-run "${ids[@]}"
  exit 0
fi

ok=0; retry=0
while IFS= read -r line; do
  case "$line" in
    ok*) ok=$((ok + 1)); log "  $line" ;;
    '#'*) ;;
    refused*docker-build-cache*|refused*docker-images*) retry=1; log "  $line" ;;
    *) log "  $line" ;;
  esac
done < <(bash "$HERE/disk-clean.sh" --unattended "${ids[@]}")
# A build was running: leave the stamp alone, so that the next daily run tries again.
[ "$low" = 1 ] && [ "$retry" = 0 ] && { mkdir -p "$(dirname "$STAMP")"; touch "$STAMP"; }

after=$(free_mb)
log "done: $ok of ${#ids[@]} items, free ${before} MB -> ${after} MB"
if [ "$after" -lt $((LOW_GB * 1024)) ]; then
  osascript -e "display notification \"Only $((after / 1024)) GB free after the automatic cleanup. Run the disk cleanup in Claude Code.\" with title \"Disk almost full\"" >/dev/null 2>&1
fi
exit 0
