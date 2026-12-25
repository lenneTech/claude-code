#!/usr/bin/env bash
# disk-guards.sh — installs, reports and removes the daily disk guards (macOS LaunchAgents).
#
#   pnpm-store-guard  prunes the pnpm store above 15 GB, at most every 14 days
#   mongo-log-guard   rotates a Homebrew MongoDB log above 1 GB (only installed when one exists)
#   docker-image-guard  removes registry images no container uses, at most every 7 days; never a
#                       local build (only installed where a docker CLI exists)
#   disk-cleanup-guard  removes stale node_modules an install restores and unused Playwright
#                       browsers, and the caches when space is low. It deletes without asking, so
#                       `install` never turns it on; only `install disk-cleanup-guard` does
#
# The guard scripts are COPIED to ~/.local/share/lt-dev/guards, together with the audit, the
# executor and the two libraries they source. A LaunchAgent must not point into the plugin
# cache: its path contains the plugin version and disappears on the next plugin update, after which the agent would fail silently
# every day. Re-run `install` after a plugin update to refresh the copies. While a guard runs, `install`
# changes nothing: reloading the agent kills the run (it did to the first cleanup run, 2026-12-25).
#
# Usage: disk-guards.sh install [disk-cleanup-guard]|status|uninstall [--dry-run]
# Env:   LT_DISK_GUARD_HOUR (13) — hour of the daily run; a run missed during sleep fires on wake

set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="$HOME/.local/share/lt-dev/guards"
AGENTS="$HOME/Library/LaunchAgents"
HOUR="${LT_DISK_GUARD_HOUR:-13}"
GUARDS="pnpm-store-guard mongo-log-guard docker-image-guard disk-cleanup-guard"

action="${1:-status}"
dry_run=0; opt_in=0
for arg in "${@:2}"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    disk-cleanup-guard) opt_in=1 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

if [ "$(uname)" != "Darwin" ]; then
  echo "disk guards use launchd and are macOS-only; on Linux run the guard scripts from a systemd user timer"
  [ "$action" = status ] && exit 0 || exit 2
fi

label() { echo "tech.lenne.lt-dev.$1"; }
plist() { echo "$AGENTS/$(label "$1").plist"; }

disabled() { launchctl print-disabled "gui/$(id -u)" 2>/dev/null | grep -q "\"$(label "$1")\" => \(disabled\|true\)"; }

running() {
  case "$(launchctl print "gui/$(id -u)/$(label "$1")" 2>/dev/null)" in *'state = running'*) return 0 ;; esac
  return 1
}

# Bash reads a script while it runs, so a copy is replaced by rename: a running guard keeps the old file.
replace() { cp "$1" "$2.new.$$" && chmod "${3:-644}" "$2.new.$$" && mv -f "$2.new.$$" "$2"; }

applies() {  # applies <guard> — whether the guard has anything to watch on this machine
  case "$1" in
    mongo-log-guard) [ -f /opt/homebrew/var/log/mongodb/mongo.log ] || [ -f /usr/local/var/log/mongodb/mongo.log ] ;;
    docker-image-guard) command -v docker >/dev/null 2>&1 || [ -x "$HOME/.docker/bin/docker" ] || [ -x /usr/local/bin/docker ] ;;
    *) return 0 ;;
  esac
}

write_plist() {  # write_plist <guard> <minute>
  local when="<key>Hour</key><integer>$HOUR</integer>"
  [ "$1" = disk-cleanup-guard ] && when=""   # every hour; the guard decides what is due
  cat > "$(plist "$1")" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$(label "$1")</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$DEST/$1.sh</string></array>
  <key>StartCalendarInterval</key>
  <dict>$when<key>Minute</key><integer>$2</integer></dict>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/lt-dev-$1.err.log</string>
  <key>ProcessType</key><string>Background</string>
  <key>LowPriorityIO</key><true/>
  <key>Nice</key><integer>10</integer>
</dict>
</plist>
EOF
}

status() {
  local g state last
  for g in $GUARDS; do
    if [ ! -f "$(plist "$g")" ]; then
      state="not installed"; [ "$g" = disk-cleanup-guard ] && state="off (opt-in: install disk-cleanup-guard)"
      applies "$g" || state="not installed (nothing to watch on this machine)"
    elif launchctl print "gui/$(id -u)/$(label "$g")" >/dev/null 2>&1; then state="active"
    elif disabled "$g"; then state="installed, switched off"
    else state="installed but not loaded"; fi
    last="$(tail -n 1 "$HOME/Library/Logs/lt-dev-$g.log" 2>/dev/null)"
    printf '%s\t%s\t%s\n' "$g" "$state" "${last:--}"
  done
}

case "$action" in
  install)
    [ "$dry_run" = 1 ] && { echo "would copy guards to ${DEST/#$HOME/~} and load the guards$([ "$opt_in" = 1 ] && echo ", disk-cleanup-guard included")"; exit 0; }
    mkdir -p "$DEST/lib" "$AGENTS"
    for g in $GUARDS; do
      # A guard starts audit and executor by path, so new files would mix versions within its run.
      running "$g" && { echo "$g is running; nothing changed. Run install again when it is done." >&2; exit 1; }
    done
    for f in lib/disk-common.sh lib/disk-learn.sh lib/ensure-node-path.sh disk-audit.sh disk-clean.sh; do replace "$SRC/$f" "$DEST/$f"; done
    minute=0
    for g in $GUARDS; do
      if ! applies "$g"; then minute=$((minute + 5)); continue; fi
      replace "$SRC/guards/$g.sh" "$DEST/$g.sh" 755
      # The cleanup guard deletes without asking: a plain install refreshes its copy and leaves it
      # off, or switched off, where the user has not turned it on.
      if [ "$g" = disk-cleanup-guard ]; then
        if [ "$opt_in" = 1 ]; then launchctl enable "gui/$(id -u)/$(label "$g")"
        elif [ ! -f "$(plist "$g")" ] || disabled "$g"; then continue; fi
      fi
      write_plist "$g" "$minute"
      launchctl bootout "gui/$(id -u)/$(label "$g")" >/dev/null 2>&1 || true
      launchctl bootstrap "gui/$(id -u)" "$(plist "$g")" || echo "failed to load $(label "$g")" >&2
      minute=$((minute + 5))
    done
    status ;;
  uninstall)
    for g in $GUARDS; do
      [ "$dry_run" = 1 ] && { echo "would unload and remove $(label "$g")"; continue; }
      launchctl bootout "gui/$(id -u)/$(label "$g")" >/dev/null 2>&1 || true
      rm -f "$(plist "$g")"
    done
    [ "$dry_run" = 1 ] || rm -rf "$DEST"
    status ;;
  status) status ;;
  *) echo "usage: disk-guards.sh install [disk-cleanup-guard]|status|uninstall [--dry-run]" >&2; exit 2 ;;
esac
