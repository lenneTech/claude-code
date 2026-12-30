#!/bin/bash
# Tests for the lt-offers hooks:
# - the plugin registers only its prompt detector; it keeps no context tied to the
#   platform's own source tree, so nothing fires differently inside that repository
# - detect-offers-project.sh ignores <task-notification> turns and the marketplace's
#   own plugin names / paths, so the keyword guard cannot fire on text the user did
#   not write
# - the prompt comes from the stdin payload only (no CLAUDE_USER_PROMPT fallback), and
#   without jq it is still read in full across escaped quotes and newlines
# - detect-offers-project.sh fires only on offers intent named in the prompt; generic
#   analytics and UI words stay quiet in every project
# - the context names the one MCP server (offers-api), where its tenant is chosen, and asks to
#   name that tenant (list_my_tenants, current: true) before the first write;
#   a "demo" in the prompt adds no demo server or demo instruction
# - concept-folder intent ("Konzeptmappe", konzept.lenne.tech, /lt-offers:offers:concept)
#   names the creating-concepts skill; "Konzept" alone is an everyday word and stays quiet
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
assert_not_contains() {
  if printf '%s' "$1" | grep -qF -- "$2"; then fail "$3"; echo "    expected NOT to contain: $2"; echo "    actual: $1"; else pass "$3"; fi
}
# $1 = hook output, $2 = label: the output mentions no demo in any spelling
assert_no_demo() {
  if printf '%s' "$1" | grep -qi -- "demo"; then fail "$2"; echo "    expected no demo hint"; echo "    actual: $1"; else pass "$2"; fi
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
for t in awk cat grep head sed tr; do
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v "$t")" > "$NOJQ_BIN/$t"
  chmod +x "$NOJQ_BIN/$t"
done

prompt_payload() {
  node -e 'process.stdout.write(JSON.stringify({ hook_event_name: "UserPromptSubmit", prompt: process.argv[1] }))' "$1"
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
detect() { local p; p=$(prompt_payload "$2"); printf "%s" "$p" | run_script detect-offers-project.sh "$1"; }

# A checkout of the offers platform itself: the hook must behave there exactly as elsewhere.
OFFERS="$TMP_ROOT/offers"
mkdir -p "$OFFERS/projects/api/src/server/modules/offer"
touch "$OFFERS/projects/api/src/server/modules/offer/offer.service.ts"

OTHER="$TMP_ROOT/other"
mkdir -p "$OTHER"

NOTE='<task-notification><task-id>a1b2</task-id><status>completed</status><result>Reviewed plugins/lt-offers and plugins/lt-showroom hooks; the Angebot demo flow works.</result></task-notification>'

echo "hooks.json: only the prompt detector is registered"
REG=$(node -e '
  const h = JSON.parse(require("fs").readFileSync(0, "utf8")).hooks;
  const cmds = Object.values(h).flat().flatMap((g) => g.hooks.map((x) => x.command || ""));
  console.log([
    Object.keys(h).join(","),
    cmds.some((c) => c.includes("detect-offers-project.sh")) ? "detect:yes" : "detect:no",
    cmds.length,
  ].join(" "));' < "$HOOKS_JSON")
assert_contains "$REG" "UserPromptSubmit detect:yes 1" "UserPromptSubmit runs detect-offers-project.sh and nothing else"
assert_hook_output "$(detect "$OTHER" 'erstelle ein Angebot für den Kunden')" "UserPromptSubmit" "creating-offers" "UserPromptSubmit output shape"
assert_hook_output "$(HOOK_PATH="$NOJQ_BIN" detect "$OTHER" 'erstelle ein Angebot für den Kunden')" "UserPromptSubmit" "creating-offers" "UserPromptSubmit output shape without jq"

echo "detect-offers-project.sh: genuine prompts"
OUT=$(detect "$OFFERS" 'erstelle ein Angebot für den Kunden')
assert_contains "$OUT" "Offer-related keywords detected" "offer prompt fires inside the platform checkout too"
assert_contains "$OUT" "**offers-api** MCP server" "an offer prompt names the offers-api server"
assert_contains "$OUT" "re-authorize the server in /mcp and choose that tenant" "an offer prompt says where the tenant is chosen"
assert_contains "$OUT" "Before the first write, name that tenant to the user" "an offer prompt asks to name the tenant before writing"
assert_contains "$OUT" "list_my_tenants marks it with current: true" "an offer prompt names the tool that marks the connection's tenant"
assert_contains "$(detect "$OTHER" 'erstelle ein Angebot für den Kunden')" "Offer-related keywords detected" "offer prompt outside the project still fires"
assert_contains "$(detect "$OFFERS" '/lt-offers:create-offer für Muster-Kunde')" "Offer-related keywords detected" "the plugin's own slash command still fires"

echo "detect-offers-project.sh: system-generated turns"
assert_silent "$(detect "$OFFERS" "$NOTE")" "task-notification turn is ignored"
assert_silent "$(HOOK_PATH="$NOJQ_BIN" detect "$OFFERS" "$NOTE")" "task-notification turn is ignored without jq"
assert_silent "$(detect "$OFFERS" '<agent-message from="probe">the Angebot demo flow works</agent-message>')" "agent message is ignored"
PEER='<cross-session-message from="uds:/tmp/cc-socks/1.sock" from-name="cli-f0" from-mode="bypass">READY: the Angebot demo flow and offers permissions work.</cross-session-message>'
assert_silent "$(detect "$OFFERS" "$PEER")" "peer session message is ignored"
assert_silent "$(HOOK_PATH="$NOJQ_BIN" detect "$OFFERS" "$PEER")" "peer session message is ignored without jq"

echo "detect-offers-project.sh: marketplace self-references"
assert_silent "$(detect "$OTHER" 'bump the lt-offers version')" "plugin name alone does not fire"
assert_silent "$(detect "$OTHER" 'fix the lt-offers platform docs')" "plugin name before a domain word does not fire"
assert_silent "$(detect "$OTHER" 'review plugins/lt-offers/skills/creating-offers/SKILL.md')" "plugin path alone does not fire"
OUT=$(detect "$OFFERS" 'erstelle ein Angebot, Notizen in plugins/lt-offers/skills/demo-notes.md')
assert_contains "$OUT" "Offer-related keywords detected" "an offer prompt that names a plugin path still fires"
OUT=$(detect "$OFFERS" 'erstelle ein Angebot mit lt-offers')
assert_contains "$OUT" "Offer-related keywords detected" "genuine offer prompt that names the plugin still fires"

echo "detect-offers-project.sh: generic words stay quiet in every project"
assert_silent "$(detect "$OTHER" 'add analytics for page views and downloads')" "analytics / views / downloads"
assert_silent "$(detect "$OTHER" 'fix the scroll position in the sources panel')" "scroll / sources"
assert_silent "$(detect "$OTHER" 'update the knowledge base briefing and the pricing template')" "knowledge base / briefing / pricing / template"
assert_silent "$(detect "$OTHER" 'show Aufrufe und Verweildauer in der Statistik')" "German analytics words"
assert_silent "$(detect "$OTHER" 'the API offers a pagination option, which this offers too')" "offer used as a verb"
assert_silent "$(detect "$OTHER" 'set up demo data for the unit test')" "demo alone"
assert_silent "$(detect "$OFFERS" 'refactor the views and downloads helpers')" "views / downloads stay quiet even in the offers project"
assert_silent "$(detect "$OFFERS" 'set up demo data for the unit test')" "demo alone stays quiet in the offers project"

assert_silent "$(detect "$OFFERS" 'show Aufrufe und Verweildauer in der Statistik')" "German analytics words stay quiet in the platform checkout"
assert_silent "$(detect "$OFFERS" 'add a pricing table content block')" "pricing table / content block stay quiet in the platform checkout"

echo "detect-offers-project.sh: offers intent fires anywhere"
assert_contains "$(detect "$OTHER" 'Erstelle ein Angebot für Beispielkunde')" "Offer-related keywords detected" "German: Angebot"
assert_contains "$(detect "$OTHER" 'Die Angebote von Muster-Kunde aktualisieren')" "Offer-related keywords detected" "German: Angebote"
assert_contains "$(detect "$OTHER" 'create an offer for Beispielkunde')" "Offer-related keywords detected" "English: an offer"
assert_contains "$(detect "$OTHER" 'draft a new offer with a pricing table')" "Offer-related keywords detected" "English: a new offer"
assert_contains "$(detect "$OTHER" 'add a pricing-table block')" "Offer-related keywords detected" "distinctive content block type"
assert_contains "$(detect "$OTHER" 'check angebote.lenne.tech')" "Offer-related keywords detected" "offers platform domain"
assert_contains "$(detect "$OTHER" '/lt-offers:create-offer für Muster-Kunde')" "Offer-related keywords detected" "/lt-offers:create-offer outside the project"
assert_contains "$(detect "$OTHER" '/lt-offers:offers:create Muster-Kunde')" "Offer-related keywords detected" "/lt-offers:offers:create"
assert_silent "$(detect "$OTHER" 'the docs for /lt-offers:offers:create need a typo fix')" "a mid-prompt mention of the command is not an invocation"

echo "detect-offers-project.sh: a demo in the prompt adds no demo server"
# Practice runs in the personal demo mode and presentations in a demo tenant, both through
# offers-api, so a "Demo" the user writes changes nothing in the hint.
for P in 'erstelle ein Angebot auf der Demo' 'create an offer for the demo' '/lt-offers:offers:create Demo' 'Demo-Angebot für die Präsentation anlegen'; do
  OUT=$(detect "$OTHER" "$P")
  assert_contains "$OUT" "**offers-api** MCP server" "\"$P\" names offers-api"
  assert_no_demo "$OUT" "\"$P\" gets no demo hint"
done
assert_no_demo "$(HOOK_PATH="$NOJQ_BIN" detect "$OTHER" 'erstelle ein Angebot auf der Demo')" "without jq: a demo prompt gets no demo hint"

echo "detect-offers-project.sh: concept folders"
OUT=$(detect "$OTHER" 'Erstelle eine Konzeptmappe für die Musterfirma aus diesen Workshop-Notizen')
assert_contains "$OUT" "Concept-folder keywords detected" "German: Konzeptmappe"
assert_contains "$OUT" "creating-concepts" "a concept prompt names the creating-concepts skill"
assert_contains "$OUT" "**offers-api** MCP server" "a concept prompt names the offers-api server"
assert_not_contains "$OUT" "Offer-related keywords detected" "a concept prompt is not reported as an offer prompt"
assert_contains "$(detect "$OTHER" 'Die Konzeptmappen von Muster-Kunde überarbeiten')" "creating-concepts" "German: Konzeptmappen"
assert_contains "$(detect "$OTHER" 'check konzept.lenne.tech/abc12345')" "creating-concepts" "concept domain"
assert_contains "$(detect "$OTHER" '/lt-offers:offers:concept Musterfirma')" "creating-concepts" "/lt-offers:offers:concept names the concept skill"
OUT=$(detect "$OTHER" 'Konzeptmappe für die Demo anlegen')
assert_contains "$OUT" "creating-concepts" "a concept prompt with a demo names the concept skill"
assert_no_demo "$OUT" "a concept prompt with a demo gets no demo hint"
assert_contains "$(detect "$OTHER" 'öffne https://konzept.lenne.tech/abc12345')" "creating-concepts" "concept domain in a URL"
assert_silent "$(detect "$OTHER" 'öffne x-konzept.lenne.tech/abc12345')" "a host that only ends in the concept domain stays quiet"
OUT=$(detect "$OTHER" 'Erstelle eine Konzeptmappe auf Basis des Angebots für die Musterfirma')
assert_contains "$OUT" "creating-concepts" "concept and offer in one prompt: concept skill"
assert_contains "$OUT" "creating-offers" "concept and offer in one prompt: offer skill"
assert_not_contains "$(detect "$OTHER" 'erstelle ein Angebot für den Kunden')" "creating-concepts" "an offer prompt does not name the concept skill"
assert_silent "$(detect "$OTHER" 'schreib ein Konzept für die Datenbankmigration')" "Konzept alone stays quiet"
assert_silent "$(detect "$OTHER" 'Konzeptpapier und Konzeptentwurf für das Caching')" "Konzept compounds other than Konzeptmappe stay quiet"
assert_silent "$(detect "$OTHER" 'the concept of the caching layer is unclear')" "English concept stays quiet"
assert_silent "$(detect "$OTHER" 'review plugins/lt-offers/skills/creating-concepts/SKILL.md')" "concept skill path alone does not fire"
assert_silent "$(detect "$OFFERS" '<task-notification><result>Konzeptmappe auf konzept.lenne.tech geprüft</result></task-notification>')" "concept words in a task-notification are ignored"

echo "detect-offers-project.sh: pasted material"
# Workshop notes and customer mails arrive pasted, wrapped in <pasted_content> markers,
# and routinely mention a "Live-Demo": the prompt still fires, with no demo hint.
PASTED_BLOCK=$(printf 'Erstelle eine Konzeptmappe für die Musterfirma aus diesen Workshop-Notizen:\n\n<pasted_content id="ab12">\nWorkshop 12.09.: Ziele, Personas, Live-Demo des Klick-Prototyps\n</pasted_content id="ab12">')
OUT=$(detect "$OTHER" "$PASTED_BLOCK")
assert_contains "$OUT" "creating-concepts" "pasted notes: the concept prompt still fires"
assert_no_demo "$OUT" "pasted notes: no demo hint"
assert_contains "$(HOOK_PATH="$NOJQ_BIN" detect "$OTHER" "$PASTED_BLOCK")" "creating-concepts" "pasted notes without jq: the concept prompt still fires"
PASTED_INLINE='Erstelle ein Angebot aus dieser Mail: <pasted_content id="cd34">Bitte zeigen Sie uns die Demo nächste Woche.</pasted_content id="cd34"> Danke'
assert_contains "$(detect "$OTHER" "$PASTED_INLINE")" "Offer-related keywords detected" "pasted inline: the offer prompt still fires"

echo "detect-offers-project.sh: large prompts without jq"
# The escape-aware fallback once took ~50 s on a 20 KB prompt (bash pattern substitution
# over the whole string), so every large paste hit the 5 s hook timeout. The offer request
# sits at the very end, so a parser that reads only the start of the prompt fails here.
LARGE=$(node -e 'process.stdout.write("Erstelle eine Konzeptmappe. " + "Notiz mit \"Zitat\" und Zeilenumbruch\n".repeat(600) + "Bitte auch ein Angebot dazu anlegen")')
START=$SECONDS
OUT=$(HOOK_PATH="$NOJQ_BIN" detect "$OTHER" "$LARGE")
ELAPSED=$((SECONDS - START))
assert_contains "$OUT" "creating-concepts" "without jq: a 20 KB prompt names the concept skill"
assert_contains "$OUT" "creating-offers" "without jq: a 20 KB prompt is read to its last line"
if [ "$ELAPSED" -le 3 ]; then pass "without jq: a 20 KB prompt is parsed well inside the hook timeout (${ELAPSED}s)"; else fail "without jq: a 20 KB prompt took ${ELAPSED}s"; fi

echo "detect-offers-project.sh: prompt parsing without jq"
# JSON.stringify escapes the quotes and the newline; a plain "[^"]*" match stopped at
# the first \" and never saw the rest of the prompt.
ESCAPED=$(printf 'Kunde schrieb "bitte dringend"\nErstelle ein Angebot')
OUT=$(HOOK_PATH="$NOJQ_BIN" detect "$OTHER" "$ESCAPED")
assert_contains "$OUT" "Offer-related keywords detected" "without jq: text after an escaped quote and a newline is read"
assert_silent "$(HOOK_PATH="$NOJQ_BIN" detect "$OTHER" "$(printf 'the "views" and "downloads"\nare slow')")" "without jq: generic words stay quiet"
assert_contains "$(HOOK_PATH="$NOJQ_BIN" detect "$OTHER" "$(printf 'Kunde: "A"\ncreate an offer')")" "**offers-api** MCP server" "without jq: English offer after an escaped quote names offers-api"

echo "detect-offers-project.sh: prompt source"
assert_silent "$(printf '{"hook_event_name":"UserPromptSubmit","prompt":""}' | EXTRA_PROMPT_ENV='erstelle ein Angebot auf der demo' run_script detect-offers-project.sh "$OFFERS")" "CLAUDE_USER_PROMPT is not read"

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
T=$(open_stdin_seconds detect-offers-project.sh "$OTHER" "$(prompt_payload 'erstelle ein Angebot')")
if [ "$T" -le 6 ]; then pass "detect-offers-project.sh returns while stdin stays open (${T}s)"; else fail "detect-offers-project.sh waited ${T}s on an open stdin"; fi

echo ""
echo "─────────────────────────────────────────"
echo "Total: $((PASS + FAIL)) | Passed: $PASS | Failed: $FAIL"
[ "$FAIL" -gt 0 ] && exit 1 || exit 0
