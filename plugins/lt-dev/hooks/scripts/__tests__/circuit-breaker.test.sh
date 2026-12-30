#!/bin/bash
# Tests for circuit-breaker.sh and circuit-breaker-reset.sh: the failure counter belongs to one
# agent. Agents running in parallel send the same session_id, so a counter per session would add
# up their failures (measured 2026-12-30: six agents with one failure each stopped the sixth).
#
# Run: bash hooks/scripts/__tests__/circuit-breaker.test.sh

set -u

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }

SESSION="cb-test-$$"
STATE_DIR="/tmp/.claude-circuit-breaker"
trap 'rm -f "$STATE_DIR/$SESSION"-*' EXIT

# $1 = script, $2 = agent id ("" = main thread), $3 = error text
run() {
  local agent=""
  [ -n "$2" ] && agent="\"agent_id\":\"$2\","
  printf '{"session_id":"%s",%s"tool_name":"Bash","error":"%s"}' "$SESSION" "$agent" "${3:-boom}" |
    env CLAUDE_SKIP_CIRCUIT_BREAKER=0 CLAUDE_CB_THRESHOLD=3 "$BASH" "$SCRIPT_DIR/$1" 2>/dev/null
}

echo "separate agents"
OUT=""
for n in 1 2 3 4 5 6; do OUT="$OUT$(run circuit-breaker.sh "agent-$n")"; done
[ -z "$OUT" ] && pass "six agents with one failure each stay quiet" || { fail "six agents with one failure each stay quiet"; echo "    actual: $OUT"; }

echo "one agent in a loop"
LAST=""
for n in 1 2 3 4 5; do LAST=$(run circuit-breaker.sh "agent-1"); done
case "$LAST" in *'"continue":false'*|*'"continue": false'*) pass "six failures of one agent stop it" ;; *) fail "six failures of one agent stop it"; echo "    actual: $LAST" ;; esac

echo "reset"
run circuit-breaker.sh "" one >/dev/null
run circuit-breaker.sh "" two >/dev/null
run circuit-breaker-reset.sh "agent-2" >/dev/null
OUT=$(run circuit-breaker.sh "" three)
case "$OUT" in *HALF_OPEN*) pass "another agent's success does not reset the main thread" ;; *) fail "another agent's success does not reset the main thread"; echo "    actual: $OUT" ;; esac
run circuit-breaker-reset.sh "" >/dev/null
OUT=$(run circuit-breaker.sh "" four)
[ -z "$OUT" ] && pass "the own success resets the counter" || { fail "the own success resets the counter"; echo "    actual: $OUT"; }

echo ""
echo "Total: $((PASS + FAIL)) | Passed: $PASS | Failed: $FAIL"
[ "$FAIL" -gt 0 ] && exit 1 || exit 0
