#!/bin/bash
# Tests for the lt-showroom hooks:
# - the post-compaction context is registered on SessionStart (matcher "compact") and
#   answers in the SessionStart output shape; PostCompact output never reaches Claude
# - the plugin keeps no context tied to the platform's own source tree: a checkout of the
#   showroom platform gets exactly what any other project gets
# - detect-analyzable-project.sh ignores <task-notification> turns and the marketplace's
#   own plugin names / paths
# - the prompt comes from the stdin payload only (no CLAUDE_USER_PROMPT fallback), and
#   without jq it is still read in full across escaped quotes and newlines
# - detect-analyzable-project.sh needs showroom / showcase intent: "demo" or
#   "screenshot" in an ordinary dev prompt stays quiet
# - sweep-screenshot-sessions.sh runs on every SessionEnd, returns within the 1.5 s budget,
#   and cleans only the screenshot runs of the ending session
#
# Run: bash hooks/scripts/__tests__/hooks.test.sh
#
# Exits 0 on success, prints failures on stdout.

set -u

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
HOOKS_JSON="$SCRIPT_DIR/../hooks.json"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }

assert_contains() {
  if printf '%s' "$1" | grep -qF -- "$2"; then pass "$3"; else fail "$3"; echo "    expected to contain: $2"; echo "    actual: $1"; fi
}
assert_silent() {
  if [ -z "$1" ]; then pass "$2"; else fail "$2"; echo "    expected: silent"; echo "    actual: $1"; fi
}
# $1 = hook output, $2 = expected hookEventName, $3 = text additionalContext must contain, $4 = label
assert_hook_output() {
  local got
  got=$(printf '%s' "$1" | node -e '
    const o = JSON.parse(require("fs").readFileSync(0, "utf8")).hookSpecificOutput;
    process.stdout.write(o.hookEventName + "\n" + o.additionalContext);' 2>/dev/null)
  if [ "$(printf '%s' "$got" | head -1)" = "$2" ] && printf '%s' "$got" | grep -qF -- "$3"; then
    pass "$4"
  else
    fail "$4"; echo "    expected hookEventName $2 with context containing: $3"; echo "    actual: $1"
  fi
}

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

# A PATH without jq, so the scripts take their grep/sed fallback.
NOJQ_BIN="$TMP_ROOT/nojq-bin"; mkdir -p "$NOJQ_BIN"
for t in cat grep head sed tr; do
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v "$t")" > "$NOJQ_BIN/$t"
  chmod +x "$NOJQ_BIN/$t"
done

prompt_payload() {
  node -e 'process.stdout.write(JSON.stringify({ hook_event_name: "UserPromptSubmit", prompt: process.argv[1] }))' "$1"
}
session_payload() {
  node -e 'process.stdout.write(JSON.stringify({ hook_event_name: "SessionStart", source: process.argv[1] }))' "$1"
}

# $1 = script, $2 = project dir; payload on stdin. CLAUDE_USER_PROMPT is cleared unless
# a test sets it through EXTRA_PROMPT_ENV.
run_script() {
  local extra=()
  [ -n "${EXTRA_PROMPT_ENV:-}" ] && extra=("CLAUDE_USER_PROMPT=$EXTRA_PROMPT_ENV")
  env -u CLAUDE_USER_PROMPT CLAUDE_CODE_ENTRYPOINT= LT_PLUGIN_HOOKS_SKIP= \
    ${extra[@]+"${extra[@]}"} \
    CLAUDE_PROJECT_DIR="$2" PATH="${HOOK_PATH:-$PATH}" "$BASH" "$SCRIPT_DIR/$1" 2>/dev/null
}
# The payload is built before the pipe starts: hooks read stdin for at most 2 s, and a slow node start on a busy runner made the hook read nothing (windows-latest, v8.27.2 tag run, 2026-10-19).
analyzable() { local p; p=$(prompt_payload "$2"); printf "%s" "$p" | run_script detect-analyzable-project.sh "$1"; }

# A checkout of the showroom platform itself: no special treatment.
SHOWROOM="$TMP_ROOT/showroom"
mkdir -p "$SHOWROOM"
echo '{"name":"showroom"}' > "$SHOWROOM/package.json"

APP="$TMP_ROOT/app"
mkdir -p "$APP"
echo '{"name":"some-app"}' > "$APP/package.json"

SHOWCASED="$TMP_ROOT/showcased"
mkdir -p "$SHOWCASED"
touch "$SHOWCASED/SHOWCASE.md"

NOTE='<task-notification><task-id>a1b2</task-id><status>completed</status><result>Reviewed plugins/lt-offers and plugins/lt-showroom hooks; the showroom demo, showcase screenshots and portfolio analysis work.</result></task-notification>'

echo "hooks.json: post-compaction context runs on SessionStart compact"
REG=$(node -e '
  const h = JSON.parse(require("fs").readFileSync(0, "utf8")).hooks;
  const uses = (g) => g.hooks.some((x) => (x.command || "").includes("post-compact-context.sh"));
  const fires = (g, src) => new RegExp("^(?:" + (g.matcher || ".*") + ")$").test(src);
  const ss = h.SessionStart || [];
  console.log([
    ss.some((g) => uses(g) && fires(g, "compact")) ? "compact:yes" : "compact:no",
    ss.some((g) => uses(g) && ["startup", "resume", "clear"].some((s) => fires(g, s))) ? "other:yes" : "other:no",
    (h.PostCompact || []).some(uses) ? "postcompact:yes" : "postcompact:no",
  ].join(" "));' < "$HOOKS_JSON")
assert_contains "$REG" "compact:yes" "registered on SessionStart for source compact"
assert_contains "$REG" "other:no" "not registered for startup/resume/clear"
assert_contains "$REG" "postcompact:no" "no PostCompact registration left (its output never reaches Claude)"
CMDS=$(node -e '
  const h = JSON.parse(require("fs").readFileSync(0, "utf8")).hooks;
  console.log(Object.values(h).flat().flatMap((g) => g.hooks.map((x) => (x.command || "").replace(/.*scripts\//, "").replace(/"$/, ""))).sort().join(" "));' < "$HOOKS_JSON")
assert_contains "$CMDS" "detect-analyzable-project.sh post-compact-context.sh sweep-screenshot-sessions.sh" "only the detector, the compaction hook and the screenshot sweep are registered"

echo "hooks.json: screenshot runs are swept when a session ends"
SWEEP_REG=$(node -e '
  const h = JSON.parse(require("fs").readFileSync(0, "utf8")).hooks;
  const g = (h.SessionEnd || []).find((x) => x.hooks.some((y) => (y.command || "").includes("sweep-screenshot-sessions.sh")));
  console.log(g ? `registered matcher:${g.matcher || "all"}` : "missing");' < "$HOOKS_JSON")
assert_contains "$SWEEP_REG" "registered matcher:all" "SessionEnd runs the sweep for every end reason (exit, clear, logout …)"

echo "sweep-screenshot-sessions.sh: cleans the ending session's runs only"
SWEEP_HOME="$TMP_ROOT/lt-showroom-home"
end_payload() { node -e 'process.stdout.write(JSON.stringify({ hook_event_name: "SessionEnd", session_id: process.argv[1], reason: "other" }))' "$1"; }
run_sweep() { LT_SHOWROOM_HOME="$SWEEP_HOME" CLAUDE_PLUGIN_ROOT="$SCRIPT_DIR/../.." "$BASH" "$SCRIPT_DIR/sweep-screenshot-sessions.sh"; }
# Owner pid = this shell, alive, so only --session can match. Git Bash's $$ is an MSYS pid that node's
# process.kill does not know; /proc/$$/winpid holds the Windows pid there.
OWNER_PID=$(cat /proc/$$/winpid 2>/dev/null || echo $$)
fake_run() { # $1 slug, $2 owning session id
  mkdir -p "$SWEEP_HOME/$1/checkout" "$SWEEP_HOME/$1/screenshots"
  node -e 'require("fs").writeFileSync(process.argv[1], JSON.stringify({ slug: process.argv[2], startedAt: new Date().toISOString(), owner: { pid: Number(process.argv[3]), sessionId: process.argv[4] }, resources: [] }))' \
    "$SWEEP_HOME/$1/session.json" "$1" "$OWNER_PID" "$2"
}
assert_silent "$(end_payload s-none | run_sweep)" "silent and immediate without any screenshot run"
fake_run ending-run s-ending
fake_run other-run s-other
START=$(date +%s)
assert_silent "$(end_payload s-ending | run_sweep)" "returns without output (the sweep is detached)"
[ $(( $(date +%s) - START )) -le 2 ] && pass "hook returns within the SessionEnd budget" || fail "hook returns within the SessionEnd budget"
for _ in $(seq 1 50); do [ -d "$SWEEP_HOME/ending-run/checkout" ] || break; sleep 0.1; done
[ ! -d "$SWEEP_HOME/ending-run/checkout" ] && pass "the ending session's clone is removed" || fail "the ending session's clone is removed"
[ -d "$SWEEP_HOME/ending-run/screenshots" ] && pass "its screenshots are kept" || fail "its screenshots are kept"
[ -d "$SWEEP_HOME/other-run/checkout" ] && pass "another live session's run is left alone" || fail "another live session's run is left alone"

echo "post-compact-context.sh: SessionStart output"
assert_hook_output "$(session_payload compact | run_script post-compact-context.sh "$SHOWCASED")" "SessionStart" "SHOWCASE.md detected" "SHOWCASE.md project: SessionStart additionalContext"
assert_hook_output "$(session_payload compact | HOOK_PATH="$NOJQ_BIN" run_script post-compact-context.sh "$SHOWCASED")" "SessionStart" "SHOWCASE.md detected" "SHOWCASE.md project without jq: SessionStart additionalContext"
assert_silent "$(session_payload startup | run_script post-compact-context.sh "$SHOWCASED")" "silent for source startup"
assert_silent "$(session_payload compact | run_script post-compact-context.sh "$APP")" "silent in a project without SHOWCASE.md"
assert_silent "$(session_payload compact | run_script post-compact-context.sh "$SHOWROOM")" "silent in the platform checkout without SHOWCASE.md"

echo "genuine prompts"
assert_contains "$(analyzable "$APP" 'take screenshots for the showroom page')" "analyzing-projects" "analyzable project + showroom prompt fires"
assert_contains "$(analyzable "$APP" 'bereite mit lt-showroom einen Showcase für dieses Projekt vor')" "analyzing-projects" "genuine prompt that names the plugin still fires"
assert_contains "$(analyzable "$APP" 'create a showcase for this project')" "analyzing-projects" "create a showcase for this project"
assert_contains "$(analyzable "$APP" 'Showroom-Eintrag anlegen')" "analyzing-projects" "Showroom-Eintrag anlegen"
assert_contains "$(analyzable "$APP" 'add a portfolio entry with the tech stack')" "analyzing-projects" "portfolio entry"
assert_contains "$(analyzable "$APP" '/lt-showroom:create')" "analyzing-projects" "the plugin's own slash command fires"

echo "detect-analyzable-project.sh: ordinary dev prompts stay quiet"
assert_silent "$(analyzable "$APP" 'take a screenshot of the failing page')" "screenshot alone"
assert_silent "$(analyzable "$APP" 'demo data for the test')" "demo alone"
assert_silent "$(analyzable "$APP" 'analyse the tech stack and write a presentation of the feature overview')" "analysis / tech stack / presentation / feature overview"
assert_silent "$(analyzable "$APP" 'fix the portfolio grid layout')" "portfolio as a UI word"
assert_silent "$(analyzable "$APP" 'the docs for /lt-showroom:create need a typo fix')" "a mid-prompt mention of the command is not an invocation"
assert_silent "$(analyzable "$TMP_ROOT" 'create a showcase for this project')" "showcase intent without a software project stays quiet"

echo "system-generated turns"
assert_silent "$(analyzable "$APP" "$NOTE")" "detect-analyzable-project: task-notification turn is ignored"
assert_silent "$(HOOK_PATH="$NOJQ_BIN" analyzable "$APP" "$NOTE")" "detect-analyzable-project: ignored without jq"
assert_silent "$(analyzable "$APP" '<agent-message from="probe">showcase screenshots and portfolio analysis work</agent-message>')" "agent message is ignored"
PEER='<cross-session-message from="uds:/tmp/cc-socks/1.sock" from-name="nest-server-dc" from-mode="bypass">READY: the showroom showcase screenshots and portfolio analysis work.</cross-session-message>'
assert_silent "$(analyzable "$APP" "$PEER")" "detect-analyzable-project: peer session message is ignored"
assert_silent "$(HOOK_PATH="$NOJQ_BIN" analyzable "$APP" "$PEER")" "detect-analyzable-project: peer message ignored without jq"

echo "marketplace self-references"
assert_silent "$(analyzable "$APP" 'bump the lt-showroom version')" "detect-analyzable-project: plugin name alone does not fire"
assert_silent "$(analyzable "$APP" 'update plugins/lt-showroom/skills/creating-showcases/SKILL.md')" "detect-analyzable-project: plugin path alone does not fire"

echo "prompt parsing without jq"
# JSON.stringify escapes the quotes and the newline; a plain "[^"]*" match stopped at
# the first \" and never saw the rest of the prompt.
assert_contains "$(HOOK_PATH="$NOJQ_BIN" analyzable "$APP" "$(printf 'the client said "urgent"\ncreate a showcase for this project')")" "analyzing-projects" "detect-analyzable-project: text after an escaped quote and a newline is read"
assert_silent "$(HOOK_PATH="$NOJQ_BIN" analyzable "$APP" "$(printf 'take a "screenshot"\nof the demo')")" "detect-analyzable-project: dev words stay quiet"
# The fallback once took ~50 s on a 20 KB prompt (bash pattern substitution over the whole
# string), so every large paste hit the 5 s hook timeout. The request sits at the very end,
# so a parser that reads only the start of the prompt fails here.
LARGE=$(node -e 'process.stdout.write("note with \"quote\" and a newline\n".repeat(600) + "create a showcase for this project.")')
START=$SECONDS
OUT=$(HOOK_PATH="$NOJQ_BIN" analyzable "$APP" "$LARGE")
ELAPSED=$((SECONDS - START))
assert_contains "$OUT" "analyzing-projects" "detect-analyzable-project: a 20 KB prompt is read in full without jq"
if [ "$ELAPSED" -le 3 ]; then pass "detect-analyzable-project: a 20 KB prompt is parsed well inside the hook timeout (${ELAPSED}s)"; else fail "detect-analyzable-project: a 20 KB prompt took ${ELAPSED}s without jq"; fi

echo "prompt source"
EMPTY='{"hook_event_name":"UserPromptSubmit","prompt":""}'
assert_silent "$(printf '%s' "$EMPTY" | EXTRA_PROMPT_ENV='create a showcase' run_script detect-analyzable-project.sh "$APP")" "detect-analyzable-project: CLAUDE_USER_PROMPT is not read"

# A stdin whose writer stays alive for 30 s: the hook must still exit within a few seconds.
# Observed in another plugin on Windows: a wrapper swallowed EOF, and an unbounded
# `$(cat)` held each hook until its timeout while a UserPromptSubmit hook blocks the model.
# The writer is killed as soon as the hook exits, so the test never waits the 30 s.
# $1 = script, $2 = project dir, $3 = payload written before stdin stays open.
# Prints the seconds the hook took.
open_stdin_seconds() {
  local pidf="$TMP_ROOT/writer.$$.$RANDOM" start=$SECONDS
  { printf '%s' "$3"; sleep 30 & echo $! > "$pidf"; wait; } 2>/dev/null |
    { run_script "$1" "$2" > /dev/null
      while [ ! -s "$pidf" ]; do sleep 0; done
      kill "$(cat "$pidf")" 2>/dev/null; }
  echo $((SECONDS - start))
}

echo "stdin that never closes"
for s in detect-analyzable-project.sh post-compact-context.sh sweep-screenshot-sessions.sh; do
  T=$(LT_SHOWROOM_HOME="$TMP_ROOT/no-runs" open_stdin_seconds "$s" "$APP" '{"hook_event_name":"SessionStart","source":"compact"}')
  if [ "$T" -le 6 ]; then pass "$s returns while stdin stays open (${T}s)"; else fail "$s waited ${T}s on an open stdin"; fi
done

echo ""
echo "─────────────────────────────────────────"
echo "Total: $((PASS + FAIL)) | Passed: $PASS | Failed: $FAIL"
[ "$FAIL" -gt 0 ] && exit 1 || exit 0
