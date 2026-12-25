#!/usr/bin/env bash
# test-queue.sh — large test runs of parallel sessions one after another instead of all at once.
#
# Sessions on one machine know nothing of each other's load. Observed 2026-12-25: test suites of three
# sessions ran at the same time on 12 cores, load 55 to 90, and each took longer than alone.
#
# Off unless ~/.config/lt-dev/test-queue holds the number of runs allowed at a time (1 = strictly one
# after another). hooks/scripts/queue-heavy-tests.sh then puts `acquire` in front of such a command.
# The slot belongs to the shell that runs the command and ends with it, however it ends: nothing has to
# be released, and a killed run never blocks the queue.
#
# Usage: test-queue.sh acquire [shell pid] [max wait seconds]   waits for a slot, first come, first served;
#                                                               the calling shell by default
#        test-queue.sh status                                   who runs, who waits
# It always exits 0: after the longest wait, or when anything goes wrong, the tests run all the same.
# One command without the queue: LT_TEST_QUEUE=0 <command>

set -u
DIR="${LT_TEST_QUEUE_DIR:-$HOME/.local/state/lt-dev/test-queue}"
SLOTS="$(head -n 1 "$HOME/.config/lt-dev/test-queue" 2>/dev/null | tr -cd '0-9')"
POLL="${LT_TEST_QUEUE_POLL:-2}"

# A pid alone is not proof: it may have been given to another process since. Fixed locale and zone:
# sessions compare what the others wrote.
born() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/ *$//'; }
# alive <file> — the file's first two lines are pid and start time of a process that still runs.
alive() {
  local pid="" since=""
  { IFS= read -r pid; IFS= read -r since; } 2>/dev/null < "$1"
  [ -n "$pid" ] && [ -n "$since" ] && [ "$(born "$pid")" = "$since" ]
}
where() { sed -n 3p "$1" 2>/dev/null; }

case "${1:-}" in
  status)
    [ "${SLOTS:-0}" -gt 0 ] || { echo "off (enable: echo 1 > ~/.config/lt-dev/test-queue)"; exit 0; }
    echo "slots: $SLOTS"
    for f in "$DIR"/slot-*; do [ -f "$f" ] && alive "$f" && echo "runs: $(where "$f")"; done
    for f in "$DIR"/wait-*; do [ -f "$f" ] && alive "$f" && echo "waits: $(where "$f")"; done
    exit 0 ;;
  acquire) ;;
  *) echo "usage: test-queue.sh acquire [shell pid] [max wait seconds] | status" >&2; exit 0 ;;
esac

owner="${2:-$PPID}"; max="${3:-900}"
[ "${SLOTS:-0}" -gt 0 ] && [ -n "$(born "$owner")" ] && mkdir -p "$DIR" 2>/dev/null || exit 0

ticket="$DIR/wait-$(date +%s)-$(printf '%07d' "$owner")"
printf '%s\n%s\n%s\n' "$owner" "$(born "$owner")" "$PWD" > "$DIR/.new-$owner" 2>/dev/null || exit 0
trap 'rm -f "$ticket"' EXIT
# Renamed into place: a half-written ticket would look like that of a dead session and be removed.
mv -f "$DIR/.new-$owner" "$ticket" 2>/dev/null || exit 0
trap 'exit 0' TERM INT HUP

start=$SECONDS; told=0
while :; do
  # The oldest waiter that still lives goes first.
  first=""
  for f in "$DIR"/wait-*; do
    if [ "$f" = "$ticket" ] || alive "$f"; then first="$f"; break; fi
    rm -f "$f"
  done
  if [ "$first" = "$ticket" ]; then
    n=1
    while [ "$n" -le "$SLOTS" ]; do
      slot="$DIR/slot-$n"
      # Only the first in line gets here, so nobody else clears or takes a slot at the same time;
      # a hard link still fails when the name exists.
      [ -e "$slot" ] && ! alive "$slot" && rm -f "$slot"
      if ln "$ticket" "$slot" 2>/dev/null; then
        [ "$told" = 0 ] || echo "test queue: waited $((SECONDS - start)) s" >&2
        exit 0
      fi
      n=$((n + 1))
    done
  fi
  if [ $((SECONDS - start)) -ge "$max" ]; then
    echo "test queue: no free slot after $max s, starting all the same" >&2; exit 0
  fi
  if [ "$told" = 0 ]; then told=1; echo "test queue: waiting, another large test run is active ($(where "$DIR/slot-1"))" >&2; fi
  sleep "$POLL"
done
