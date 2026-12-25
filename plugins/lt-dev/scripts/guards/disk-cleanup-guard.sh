#!/usr/bin/env bash
# disk-cleanup-guard — the unattended part of the disk cleanup, and it learns from its own runs.
#
# Starts every hour as a LaunchAgent, but only after the user asked for it by name
# (`disk-guards.sh install disk-cleanup-guard`). Most starts only note the free space and end. Nobody
# confirms what it deletes, so it takes only what a command brings back unchanged: STEPS below is the
# complete list, and disk-clean.sh --unattended holds its own allowlist and re-checks every item.
#
#   always         node_modules of projects untouched for 90 days, or 14 days in a linked git
#                  worktree, when a lockfile exists, git tracks nothing in it and no file was edited
#                  after the install; Playwright browsers no install uses
#   space is low   also npm/yarn/bun cache, Docker build cache, unused registry images, Xcode
#                  derived data. Low is below LOW_GB, or the higher number in
#                  ~/.config/lt-dev/disk-guard-start-gb, or on course to get there within a day
#
# Learned (lib/disk-learn.sh): the step with the most space per minute goes first, a step that gains
# nothing pauses longer (up to 14 days), a refused folder is not read again every day, and fast growth
# starts the cleanup early. Never learned: what may be deleted, and the checks before it.
#
# It steps back when the machine is overloaded, because its own reading made that worse: on
# 2026-12-25 a run read for 88 minutes at load 200 and deleted nothing.
#
# Never, on purpose: Docker volumes, anonymous ones included (they can hold a database), stopped
# containers, local images, build output (an old project may no longer build), simulators and
# device support (app data, symbols of an iOS version no device runs any more), project folders,
# worktrees, temporary folders, downloads and personal files. The audit lists them; the user decides.
# The pnpm store, the MongoDB log and the weekly image cleanup have guards of their own.
#
# Usage: disk-cleanup-guard.sh [--dry-run | --report]
#   --report   what the runs taught so far: gain and time per step, next start, growth, hints
# Env:   LT_DISK_GUARD_LOW_GB (80), LT_DISK_GUARD_MAX_LOAD (4, times the CPU cores),
#        LT_DISK_GUARD_MIN_IDLE (10 percent of the CPU; launchd runs it at background priority),
#        LT_DISK_GUARD_BUDGET (1200 s of deleting per start for the node_modules step), LT_DISK_GUARD_DOCKER_SECONDS (1800),
#        LT_DISK_CODE_ROOT (~/code)

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$HERE/lib/disk-common.sh" ] || HERE="$(dirname "$HERE")"   # run from the plugin, not from the installed copy
. "$HERE/lib/disk-common.sh"
. "$HERE/lib/disk-learn.sh"
. "$HERE/lib/ensure-node-path.sh"
# launchd starts with a bare PATH; Docker Desktop links its CLI into one of these.
export PATH="${LT_DISK_GUARD_PATH:-$HOME/.docker/bin:/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin:/usr/sbin:/sbin}"
ensure_node_on_path >/dev/null 2>&1 || true

LOW_MB=$(( ${LT_DISK_GUARD_LOW_GB:-80} * 1024 ))
# The low-space steps may start earlier than "low": the user's own number in this file, in GB.
START_MB="$(head -n 1 "$HOME/.config/lt-dev/disk-guard-start-gb" 2>/dev/null | tr -cd '0-9')"
START_MB=$(( 10#${START_MB:-0} * 1024 ))
[ "$START_MB" -gt "$LOW_MB" ] || START_MB=$LOW_MB
MAX_LOAD="${LT_DISK_GUARD_MAX_LOAD:-4}"
MIN_IDLE="${LT_DISK_GUARD_MIN_IDLE:-10}"
BUDGET="${LT_DISK_GUARD_BUDGET:-1200}"
DOCKER_SECONDS="${LT_DISK_GUARD_DOCKER_SECONDS:-1800}"
LOG="$HOME/Library/Logs/lt-dev-disk-cleanup-guard.log"
LOCK="$LEARN_DIR/lock"

# Fixed: name and class of every step. History can order and delay these, never add one.
STEPS="node-modules:always playwright-browser:always npm-cache:low yarn-cache:low bun-cache:low docker-build-cache:low docker-images:low xcode-derived-data:low"

mode=run
for arg in "$@"; do
  case "$arg" in
    --dry-run) mode=dry-run ;;
    --report) mode=report ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

log() {
  local line; line="$(date '+%Y-%m-%d %H:%M:%S') $*"
  echo "$line"
  [ "$mode" = run ] || return 0
  mkdir -p "$(dirname "$LOG")"; echo "$line" >> "$LOG"
  if [ "$(wc -l < "$LOG" | tr -d ' ')" -gt 1000 ]; then tail -n 600 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"; fi
}

# Both must hold: the 5-minute load average exceeds MAX_LOAD times the cores, and little CPU is idle.
# The load alone misleads on macOS, which counts throttled background threads too: a photo analysis
# after a reboot kept it at 100 on 12 cores while 56 % of the CPU was idle (2026-12-25).
overloaded() {
  local load cores idle
  load="${LT_DISK_LOAD:-$( { sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' || cat /proc/loadavg; } | awk '{ print $2 }' | tr , .)}"
  cores="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
  awk -v l="${load:-0}" -v m="$((MAX_LOAD * cores))" 'BEGIN { exit !(l > m) }' || return 1
  # The first sample of top covers the time since boot; without a reading the load decides.
  idle="${LT_DISK_IDLE:-$(run_killed 60 top -l 2 -s 5 -n 0 2>/dev/null | awk '/^CPU usage/ { for (i = 2; i <= NF; i++) if ($i ~ /^idle/) v = $(i - 1) } END { sub(/%.*/, "", v); sub(/,/, ".", v); print v }')}"
  awk -v i="${idle:-0}" -v m="$MIN_IDLE" 'BEGIN { exit !(i + 0 < m) }'
}

# base and cap in hours. Short of space, a pause learned in quiet times must not hold a step back.
hours_of() {
  if [ "$free" -lt $((LOW_MB / 2)) ]; then echo "6 24"
  elif [ "$1" = always ]; then echo "24 $LEARN_MAX_HOURS"
  else echo "72 $LEARN_MAX_HOURS"; fi
}

free=$(free_mb); growth=$(learn_growth "$free")
low=0; [ "$free" -lt "$START_MB" ] && low=1
early=0; [ "$low" = 0 ] && [ $((free - growth)) -lt "$START_MB" ] && [ "$growth" -gt 0 ] && early=1

if [ "$mode" = report ]; then
  echo "free $((free / 1024)) GB, fills up by $((growth / 1024)) GB a day, low-space steps: $([ $((low + early)) -gt 0 ] && echo on || echo off)"
  printf 'step\truns\tmedian_mb\tmedian_s\tremoved\trefused\tpause_h\tproblems\n'
  for s in $STEPS; do
    name="${s%%:*}"; rows="$(learn_rows "$name")"
    [ -n "$rows" ] || { printf '%s\t0\t-\t-\t-\t-\t-\t-\n' "$name"; continue; }
    good="$(awk -F'\t' '$7 == "ok"' <<< "$rows")"; mb=-; secs=-
    [ -n "$good" ] && { mb="$(learn_median 6 <<< "$good")"; secs="$(learn_median 3 <<< "$good")"; }
    # shellcheck disable=SC2046  # two numbers
    pause="$(learn_interval "$name" $(hours_of "${s##*:}"))"
    awk -F'\t' -v OFS='\t' -v name="$name" -v mb="$mb" -v secs="$secs" -v pause="$pause" '
      { a += $4; b += $5; if ($7 != "ok") n[$7]++ }
      END { p = ""; for (k in n) p = p (p == "" ? "" : ", ") n[k] " " k; print name, NR, mb, secs, a, b, pause, (p == "" ? "-" : p) }' <<< "$rows"
  done
  gained="$(learn_rows | awk -F'\t' -v now="$(learn_now)" 'now - $1 < 604800 { s += $6 } END { print s + 0 }')"
  echo "gained in 7 days: $((gained / 1024)) GB"
  while IFS= read -r name; do
    [ -e "$name" ] || echo "hint: the keep list names $(tilde "$name"), which does not exist (typo, or a finished worktree)"
  done < <(node_modules_keep_list)
  [ "$growth" -gt 10240 ] && echo "hint: the disk fills by more than 10 GB a day; run disk-audit.sh --only temp and --only docker to see what the guard may not touch"
  exit 0
fi

if [ "$mode" = run ]; then
  mkdir -p "$LEARN_DIR"
  if ! mkdir "$LOCK" 2>/dev/null; then
    pid="$(cat "$LOCK/pid" 2>/dev/null)"
    # After a crash or a reboot that pid may belong to any other process, so its command counts too.
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      case "$(ps -o command= -p "$pid" 2>/dev/null)" in *disk-cleanup-guard*) echo "already running (pid $pid)"; exit 0 ;; esac
    fi
  fi
  echo $$ > "$LOCK/pid"; trap 'rm -rf "$LOCK"' EXIT
  learn_append ticks.tsv 500 "$(learn_now)" "$free"
fi

# Which steps are due, the most productive first.
plan="$(for s in $STEPS; do
  name="${s%%:*}"; class="${s##*:}"
  [ "$class" = low ] && [ $((low + early)) -eq 0 ] && continue
  # shellcheck disable=SC2046  # two numbers
  learn_due "$name" $(hours_of "$class") && printf '%s\t%s\n' "$(learn_rate "$name")" "$name"
done | sort -rn -s -k1,1 | cut -f2)"
[ -n "$plan" ] || { [ "$mode" = run ] || log "free ${free} MB — nothing is due"; exit 0; }

# Overload: try again in an hour, unless space is nearly gone or two days passed without a finished step.
if overloaded && [ "$free" -ge $((LOW_MB / 4)) ]; then
  last="$(learn_rows | awk -F'\t' '$7 == "ok" || $7 == "unclear" { t = $1 } END { print t + 0 }')"
  first="$(awk -F'\t' '$1 ~ /^[0-9]+$/ { print $1; exit }' "$LEARN_DIR/ticks.tsv" 2>/dev/null)"
  [ "$last" -gt 0 ] || last="${first:-$(learn_now)}"
  if [ $(( $(learn_now) - last )) -lt 172800 ]; then log "free ${free} MB, machine overloaded — next try in an hour"; exit 0; fi
fi

[ "$early" = 1 ] && log "fills up by ${growth} MB a day — cleaning before space is low"

removed=0; refused=0; partial=0
# clean <seconds, 0 = no limit> <id>... — runs the executor, logs its lines and counts them.
clean() {
  local limit="$1" line st id out rc; shift
  local cmd=(bash "$HERE/disk-clean.sh" --unattended)
  [ "$mode" = dry-run ] && cmd+=(--dry-run)
  if [ "$limit" -gt 0 ]; then out="$(run_group_killed "$limit" "${cmd[@]}" "$@")"; rc=$?; else out="$("${cmd[@]}" "$@")"; rc=$?; fi
  while IFS= read -r line; do
    case "$line" in ''|'#'*) continue ;; esac
    log "  $line"
    st="${line%%$'\t'*}"; id="${line#*$'\t'}"; id="${id%%$'\t'*}"
    case "$st" in
      ok) removed=$((removed + 1)); [ "$mode" = run ] && learn_forget "$id" ;;
      refused|failed) refused=$((refused + 1))
        case "$line" in *'pruned so far stays freed'*) partial=1 ;; esac
        case "$id" in node-modules:*) [ "$mode" = run ] && learn_refused "$id" ;; esac ;;
    esac
  done <<< "$out"
  return "$rc"
}

for step in $plan; do
  removed=0; refused=0; partial=0; result=ok; t0=$(date +%s); f0=$(free_mb)
  case "$step" in
    node-modules|playwright-browser)
      section=projects; [ "$step" = playwright-browser ] && section=playwright
      ids=()
      while IFS= read -r id; do ids+=("$id"); done < <(learn_left "$step" | learn_skip_refused)
      if [ "${#ids[@]}" -gt 0 ]; then log "  going on with ${#ids[@]} found earlier"
      else
        while IFS= read -r id; do ids+=("$id"); done < <(
          bash "$HERE/disk-audit.sh" --auto --only "$section" --no-sizes |
            awk -F'\t' -v k="$step:" '$2 == "regenerable" && index($1, k) == 1 { print $1 }' | learn_skip_refused)
      fi
      # The budget is for deleting: throttled by launchd, the search alone took 13 of 20 minutes.
      i=0; t1=$(date +%s)
      while [ "$i" -lt "${#ids[@]}" ]; do
        # Small batches: what is checked is deleted right away, and the rest waits for the next start.
        clean 0 "${ids[@]:$i:5}"; i=$((i + 5))
        [ $(( $(date +%s) - t1 )) -lt "$BUDGET" ] || break
      done
      [ "$mode" = run ] && learn_keep_left "$step" ${ids[@]+"${ids[@]:$i}"}
      [ "$i" -lt "${#ids[@]}" ] && { result=timeout; log "  time budget used, $(( ${#ids[@]} - i )) left for the next start"; } ;;
    docker-*)
      command -v docker >/dev/null 2>&1 || continue
      run_killed 20 docker info >/dev/null 2>&1 || { log "  $step: Docker is off or does not answer"; result=timeout; }
      if [ "$result" = ok ]; then
        clean "$DOCKER_SECONDS" "$step"; rc=$?
        if [ "$rc" = 142 ]; then result=timeout; partial=1; log "  $step: stopped after ${DOCKER_SECONDS} s"
        elif [ "$refused" -gt 0 ]; then result=busy; fi
      fi ;;
    npm-cache)
      # An npm install reads the cache while it runs.
      if ps -Ao command= 2>/dev/null | awk '/(^|[\/ ])npm(-cli\.js)? (install|ci|i|update)( |$)/ { f = 1 } END { exit !f }'; then result=busy
      elif [ -d "$HOME/.npm" ]; then clean 0 "$step"; fi ;;
    yarn-cache|bun-cache|xcode-derived-data) clean 0 "$step"; [ "$refused" -gt 0 ] && result=busy ;;
  esac
  [ "$mode" = run ] || continue
  gain=$(( $(free_mb) - f0 ))
  # Removed something and still less space than before: others wrote meanwhile. No basis for a pause.
  [ "$result" = ok ] && [ "$removed" -gt 0 ] && [ "$gain" -lt "-$LEARN_SMALL_MB" ] && result=unclear
  [ "$gain" -gt 0 ] || gain=0
  # Nothing removed means nothing gained, whatever other processes freed meanwhile. A Docker step cut
  # short did free something: it counts in the report, while order and pauses use finished runs only.
  [ $((removed + partial)) -gt 0 ] || gain=0
  secs=$(( $(date +%s) - t0 ))
  learn_append runs.tsv 1000 "$(learn_now)" "$step" "$secs" "$removed" "$refused" "$gain" "$result"
  log "$step: $removed removed, $refused refused, ${gain} MB in ${secs} s ($result)"
done

after=$(free_mb)
log "done: free ${free} MB -> ${after} MB"
if [ "$mode" = run ] && [ "$after" -lt "$LOW_MB" ]; then
  # Once a day, although the guard starts every hour.
  stamp="$LEARN_DIR/notified"
  if [ ! -f "$stamp" ] || [ $(( $(date +%s) - $(mtime_of "$stamp") )) -ge 86400 ]; then
    touch "$stamp"
    osascript -e "display notification \"Only $((after / 1024)) GB free after the automatic cleanup. Run the disk cleanup in Claude Code.\" with title \"Disk almost full\"" >/dev/null 2>&1
  fi
fi
exit 0
