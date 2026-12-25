#!/usr/bin/env bash
# disk-learn.sh — what disk-cleanup-guard remembers about its own runs, and what it derives from it.
#
# The boundary (Kai, 2026-12-25): learned are ORDER, TIMING and EFFORT, nothing else. Which kinds
# may be deleted is fixed in the guard and in disk-clean.sh --unattended, and every safety check runs
# fresh before each deletion. These files can therefore be wrong, stale or tampered with and still
# never cause a deletion the code does not allow; a line that does not parse is ignored, and without
# history the defaults apply.
#
# State (local only: refusals.tsv holds project paths, so it never belongs in a repository):
#   runs.tsv      epoch, step, seconds, removed, refused, gained MB (df), result (ok|unclear|busy|timeout);
#                 unclear: it removed something, but others wrote more meanwhile, so the gain is unknown
#   ticks.tsv     epoch, free MB — one line per hourly start, for the growth forecast
#   refusals.tsv  epoch, times refused in a row, id
#   left-<step>   ids found but not reached within the time budget
#
# Source it after disk-common.sh.

LEARN_DIR="${LT_DISK_LEARN_DIR:-$HOME/.local/state/lt-dev/disk-cleanup}"
LEARN_SMALL_MB="${LT_DISK_LEARN_SMALL_MB:-200}"   # a run that gains less counts as not worth it
# shellcheck disable=SC2034  # read by the guard
LEARN_MAX_HOURS=336                               # no step pauses longer than 14 days
LEARN_BUSY_PER_DAY=6

learn_now() { echo "${LT_DISK_NOW:-$(date +%s)}"; }

# learn_append <file> <keep lines> <field>... — one tab-separated line, file length bounded.
learn_append() {
  local f="$LEARN_DIR/$1" keep="$2"; shift 2
  mkdir -p "$LEARN_DIR" 2>/dev/null || return 0
  (IFS=$'\t'; printf '%s\n' "$*") >> "$f"
  if [ "$(wc -l < "$f" | tr -d ' ')" -gt $((keep + 100)) ]; then tail -n "$keep" "$f" > "$f.tmp" && mv "$f.tmp" "$f"; fi
}

# learn_rows [step] — the valid lines of runs.tsv, oldest first.
learn_rows() {
  [ -f "$LEARN_DIR/runs.tsv" ] || return 0
  awk -F'\t' -v s="${1:-}" -v now="$(learn_now)" '
    NF == 7 && $1 ~ /^[0-9]+$/ && $1 <= now + 60 && $3 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ && $5 ~ /^[0-9]+$/ &&
    $6 ~ /^[0-9]+$/ && $7 ~ /^(ok|unclear|busy|timeout)$/ && (s == "" || $2 == s)' "$LEARN_DIR/runs.tsv"
}

# learn_median <column> — median of that column over the last five lines on stdin, 0 without input.
# A median, because df also sees what every other process wrote meanwhile.
learn_median() {
  tail -n 5 | cut -f"$1" | sort -n | awk '{ v[NR] = $1 } END { print NR ? v[int((NR + 1) / 2)] : 0 }'
}

# learn_interval <step> <base hours> <cap hours> — hours until the step is due again. Each run in a row
# that gained next to nothing doubles the pause up to the cap; one good run brings the base back.
learn_interval() {
  learn_rows "$1" | awk -F'\t' -v base="$2" -v cap="$3" -v small="$LEARN_SMALL_MB" '
    $7 == "ok" { if ($6 < small) n++; else n = 0 }
    END { h = base; while (n-- > 1 && h < cap) h *= 2; print (h > cap ? cap : h) }'
}

# learn_due <step> <base hours> <cap hours> — true when the step should run now. Busy or timed-out
# attempts come back with the next hourly start; those that removed nothing at most LEARN_BUSY_PER_DAY
# times a day.
learn_due() {
  local every; every="$(learn_interval "$@")"
  learn_rows "$1" | awk -F'\t' -v now="$(learn_now)" -v every="$every" -v max="$LEARN_BUSY_PER_DAY" '
    $7 == "ok" || $7 == "unclear" { last = $1; next } $4 == 0 && now - $1 < 86400 { busy++ }
    END { exit !((!last || now - last >= every * 3600 - 300) && busy < max) }'
}

# learn_rate <step> — median MB gained per minute; a step never measured comes first, to be measured.
learn_rate() {
  local rows gain secs
  rows="$(learn_rows "$1" | awk -F'\t' '$7 == "ok"')"
  [ -n "$rows" ] || { echo 999999999; return; }
  gain="$(learn_median 6 <<< "$rows")"; secs="$(learn_median 3 <<< "$rows")"
  echo $(( gain * 60 / (secs > 0 ? secs : 1) ))
}

# learn_growth <free MB now> — MB the disk fills up per day, from the oldest tick 6 to 30 hours back; 0
# when it does not fill or the history is too short.
learn_growth() {
  [ -f "$LEARN_DIR/ticks.tsv" ] || { echo 0; return; }
  awk -F'\t' -v now="$(learn_now)" -v free="$1" '
    NF == 2 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && now - $1 >= 21600 && now - $1 <= 108000 && !t { t = $1; f = $2 }
    END { d = t ? (f - free) * 86400 / (now - t) : 0; printf "%d\n", (d > 0 ? d : 0) }' "$LEARN_DIR/ticks.tsv"
}

# learn_refused <id> / learn_forget <id> — an item the executor refused is looked at again after 2, 4, 8
# and then every 14 days: proving that a node_modules was edited reads every file in it.
learn_forget() {
  local f="$LEARN_DIR/refusals.tsv"
  [ -f "$f" ] || return 0
  ID="$1" awk -F'\t' '$3 != ENVIRON["ID"]' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}
learn_refused() {
  local n
  n="$(ID="$1" awk -F'\t' '$3 == ENVIRON["ID"] && $2 ~ /^[0-9]+$/ { n = $2 } END { print n + 1 }' "$LEARN_DIR/refusals.tsv" 2>/dev/null)"
  learn_forget "$1"
  learn_append refusals.tsv 2000 "$(learn_now)" "${n:-1}" "$1"
}

# learn_skip_refused — filters ids on stdin: drops those whose pause after a refusal is not over.
learn_skip_refused() {
  local f="$LEARN_DIR/refusals.tsv"
  [ -f "$f" ] || f=/dev/null
  awk -F'\t' -v now="$(learn_now)" -v f="$f" '
    BEGIN { while ((getline l < f) > 0) if (split(l, a, "\t") == 3 && a[1] ~ /^[0-9]+$/ && a[1] <= now + 60 && a[2] ~ /^[0-9]+$/) {
      d = a[2] > 3 ? 14 : 2 ^ a[2]; if (now - a[1] < d * 86400 - 300) skip[a[3]] = 1 } }
    !($0 in skip)'
}

# learn_keep_left <step> [id...] / learn_left <step> — what a run found and did not reach. The next start
# goes on there for a day instead of searching again: throttled by launchd, a search took 50 minutes
# (2026-12-25). Safe, because the executor repeats every check, the age included, before it deletes.
learn_keep_left() {
  local f="$LEARN_DIR/left-$1"; shift
  if [ $# -eq 0 ]; then rm -f "$f"; return 0; fi
  # Going on must not renew the age of the list, or it would never be searched again.
  local ref=""; [ -f "$f" ] && { ref="$f.age"; touch -r "$f" "$ref"; }
  printf '%s\n' "$@" > "$f"
  [ -n "$ref" ] && { touch -r "$ref" "$f"; rm -f "$ref"; }
  return 0
}
learn_left() {
  local f="$LEARN_DIR/left-$1"
  [ -f "$f" ] && [ $(( $(learn_now) - $(mtime_of "$f") )) -lt 86400 ] || { rm -f "$f"; return 0; }
  awk -v k="$1:" 'index($0, k) == 1' "$f"
}
