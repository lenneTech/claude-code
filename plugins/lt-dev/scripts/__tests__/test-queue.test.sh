#!/bin/bash
# Tests for scripts/test-queue.sh and hooks/scripts/queue-heavy-tests.sh: large test runs of parallel
# sessions take turns, a dead run never blocks the queue, and nothing happens unless it is switched on.
#
# Run: bash scripts/__tests__/test-queue.test.sh
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
Q="$ROOT/scripts/test-queue.sh"; HOOK="$ROOT/hooks/scripts/queue-heavy-tests.sh"
if [ -z "$(ps -o lstart= -p $$ 2>/dev/null)" ] || ! command -v jq >/dev/null 2>&1; then echo "skipped: no ps -o lstart or no jq here"; exit 0; fi
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home" LT_TEST_QUEUE_DIR="$T/q" LT_TEST_QUEUE_POLL=0.1
CONF="$HOME/.config/lt-dev/test-queue"; mkdir -p "${CONF%/*}"
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1${2:+ ($2)}"; }
is() { [ "$1" = "$2" ] && ok "$3" || fail "$3" "got '$1', expected '$2'"; }

echo "queue"
# run <name> <seconds> — a session's shell: queue first, then the test run.
run() { bash -c 'bash "$1" acquire $$ "${4:-30}" 2>>"$5/err"; echo "+$2" >> "$5/log"; sleep "$3"; echo "-$2" >> "$5/log"' _ "$Q" "$1" "$2" "${3:-30}" "$T"; }
order() { tr '\n' ' ' < "$T/log"; }
fresh() { rm -rf "$T/q" "$T/log" "$T/err"; : > "$T/log"; : > "$T/err"; }
fresh; run a 0.5 & run b 0.5 & wait
case "$(order)" in "+a +b "* | "+b +a "*) ok "without the switch both run at once" ;; *) fail "without the switch both run at once" "$(order)" ;; esac
[ -e "$T/q" ] && fail "and nothing is written" || ok "and nothing is written"
echo 1 > "$CONF"
fresh; run a 1.5 & sleep 0.4; run b 0.2 & sleep 1.1; run c 0.2 & wait
is "$(order)" "+a -a +b -b +c -c " "one after another, first come, first served"
grep -q 'waiting, another large test run' "$T/err" && ok "a waiting run says so" || fail "a waiting run says so"
is "$(ls "$T/q" | grep -c '^wait-')" 0 "no ticket is left"
fresh; for n in 1 2 3 4 5 6; do run $n 0.2 & done; wait
awk '/^\+/ { if (++n > 1) bad = 1 } /^-/ { n-- } END { exit bad || NR != 12 }' "$T/log" && ok "six at the same moment never overlap" || fail "six at the same moment never overlap" "$(order)"
echo 2 > "$CONF"; fresh; run a 1 & sleep 0.3; run b 1 & sleep 0.3; run c 0.1 & wait
case "$(order)" in "+a +b -a "*) ok "two slots let two run" ;; *) fail "two slots let two run" "$(order)" ;; esac
echo 1 > "$CONF"; fresh
bash -c 'bash "$1" acquire $$; exec sleep 30' _ "$Q" & victim=$!; sleep 0.6
assert="$(HOME="$HOME" bash "$Q" status)"; case "$assert" in *"runs: "*) ok "status shows the active run" ;; *) fail "status shows the active run" "$assert" ;; esac
kill -9 "$victim"; wait "$victim" 2>/dev/null; run b 0
is "$(order)" "+b -b " "a killed run frees its slot"
# ps prints the start time in the caller's language and time zone.
echo 1 > "$CONF"; fresh; TZ=Asia/Tokyo run a 1 & sleep 0.4; TZ=America/New_York run b 0 & wait
is "$(order)" "+a -a +b -b " "sessions in different time zones see each other"
fresh; mkdir -p "$T/q"; printf '%s\n%s\n%s\n' $$ "Thu Jan 1 00:00:00 1970" /x > "$T/q/slot-1"; run b 0
is "$(cat "$T/err")" "" "a pid given to another process does not hold the slot"
fresh; mkdir -p "$T/q"; { echo $$; LC_ALL=C TZ=UTC0 ps -o lstart= -p $$ | tr -s ' ' | sed 's/ *$//'; echo /x; } > "$T/q/slot-1"; run b 0 1
is "$(order)" "+b -b " "after the longest wait the tests run all the same"
grep -q 'no free slot after 1 s' "$T/err" && ok "and it says so" || fail "and it says so"

echo "hook"
hook() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c, description: "d", timeout: 5000}}' | bash "$HOOK"; }
hit() { hook "$1" | jq -e --arg c "$1" '.hookSpecificOutput.updatedInput | (.command | startswith("bash ") and endswith(" acquire\n" + $c)) and .description == "d" and .timeout == 5000' >/dev/null 2>&1 && ok "queued: $1" || fail "queued: $1" "$(hook "$1")"; }
miss() { is "$(hook "$1")" "" "left alone: $1"; }
for c in 'pnpm run check' 'pnpm test' 'cd projects/api && pnpm run test:e2e' 'CI=1 npm test' 'pnpm --filter api run check:fix 2>&1 | tail -5' 'npx playwright test' 'pnpm exec vitest run' \
  'lt dev test' $'set -e\npnpm -C projects/app test' 'timeout 600 pnpm run check'; do hit "$c"; done
for c in 'pnpm run build' 'pnpm test tests/a.spec.ts' 'npx playwright test --list' 'git commit -m "run pnpm test"' 'echo vitest' 'pnpm run testing' 'pnpm install' 'npx vitest --version' 'LT_TEST_QUEUE=0 pnpm test' 'cat pnpm-test.log'; do miss "$c"; done
is "$(hook 'pnpm test' | jq -r .hookSpecificOutput.updatedInput.command | head -n 1)" 'bash ~/.local/share/lt-dev/test-queue.sh acquire' "the wait is one fixed command, so one exact permission rule covers it"
echo old > "$HOME/.local/share/lt-dev/test-queue.sh"; hook 'pnpm test' >/dev/null
cmp -s "$Q" "$HOME/.local/share/lt-dev/test-queue.sh" && ok "an outdated copy is replaced" || fail "an outdated copy is replaced"
rm "$CONF"; miss 'pnpm test'
echo 0 > "$CONF"; miss 'pnpm run check'
echo 1 > "$CONF"; fresh
c="$(hook 'pnpm test' | jq -r .hookSpecificOutput.updatedInput.command)"; mkdir -p "$T/bin"; printf '#!/bin/bash\nls "$LT_TEST_QUEUE_DIR"; exit 3\n' > "$T/bin/pnpm"; chmod +x "$T/bin/pnpm"
out="$(PATH="$T/bin:$PATH" bash -c "$c")"; is "$? $out" "3 slot-1" "the rewritten command holds the slot and keeps its exit code"

echo ""; echo "$PASS passed, $FAIL failed"; [ "$FAIL" = 0 ]
