#!/bin/bash
# PreToolUse hook on Bash: puts a large test run into the machine-wide queue (scripts/test-queue.sh).
#
# Only on machines whose user switched the queue on (~/.config/lt-dev/test-queue holds a number above 0);
# everywhere else it ends before it reads anything. The command itself stays as it is, a wait is put in
# front. Permission rules see both commands, so whoever works with prompts allows exactly
# `Bash(bash ~/.local/share/lt-dev/test-queue.sh acquire)` along with the test command. That is why the
# script is copied to a path without version and the line holds no variable: Claude Code refuses to check
# `$$`, and a rule with a `*` in the path also approves `bash -c "<anything>"` (both 2026-12-25).
#
# Large: a package manager's check / test / test:* script, or playwright test, vitest, jest, lt dev test,
# without a single test file named. Fail-open: no jq, no match, nothing changes.

set -u

slots="$(head -n 1 "$HOME/.config/lt-dev/test-queue" 2>/dev/null | tr -cd '0-9')"
[ "${slots:-0}" -gt 0 ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

. "${0%/*}/_read-stdin.sh"
read_hook_input 2
cmd="$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)"
[ -n "$cmd" ] || exit 0

case "$cmd" in *test-queue.sh* | *LT_TEST_QUEUE=0*) exit 0 ;; esac
pre='(^|[;&|(])[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|time|env|exec|timeout [0-9]+[smh]?)[[:space:]]+)*'
opt='([[:space:]]+(-C|--dir|--filter|--prefix|-F|--cwd)[[:space:]=][^[:space:]]+|[[:space:]]+-[^[:space:]]+)*'
end='([[:space:];&|)]|$)'
pm="(pnpm|npm|yarn|bun)${opt}([[:space:]]+run)?${opt}[[:space:]]+(check|test|t)(:[A-Za-z0-9:_-]+)?$end"
runner="((npx|bunx|pnpm${opt}([[:space:]]+exec)?|yarn)[[:space:]]+(-[^[:space:]]+[[:space:]]+)*)?(playwright test|vitest|jest|lt dev test)$end"
printf '%s\n' "$cmd" | grep -qE "$pre($pm|$runner)" || exit 0
printf '%s\n' "$cmd" | grep -qE '\.(spec|test|e2e-spec|cy)\.[cm]?[jt]sx?|--(list|help|version)([[:space:]]|$)' && exit 0

queue="$(cd "${0%/*}/../../scripts" 2>/dev/null && pwd)/test-queue.sh"
[ -f "$queue" ] || exit 0
copy="$HOME/.local/share/lt-dev/test-queue.sh"
cmp -s "$queue" "$copy" || {
  mkdir -p "${copy%/*}" && cp "$queue" "$copy.$$" && mv -f "$copy.$$" "$copy"
} 2>/dev/null || exit 0
# A command that reaches its timeout while it waits moves to the background and goes on there.
printf '%s' "$HOOK_INPUT" | jq -c '
  .tool_input as $i | {hookSpecificOutput: {hookEventName: "PreToolUse",
    updatedInput: ($i + {command: ("bash ~/.local/share/lt-dev/test-queue.sh acquire\n" + $i.command)})}}'
exit 0
