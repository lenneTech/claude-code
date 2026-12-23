#!/bin/bash
# Skip in non-interactive headless mode (claude -p)
. "${0%/*}/_headless-skip.sh"

# Injects creating-offers context when the user's prompt shows real offers intent: it
# names the offers domain ("Angebot"/"Angebote", "offer" used as a noun about a
# business offer, a distinctive content block type, the offers-api MCP server,
# angebote.lenne.tech) or starts with a /lt-offers: command.
# Injects creating-concepts context when it names a concept folder ("Konzeptmappe",
# konzept.lenne.tech) or starts with /lt-offers:offers:concept. "Konzept" alone is an
# everyday word for any plan and never fires.
# Generic analytics or UI words (views, downloads, scroll, sources, analytics ...)
# never fire: they occur in every web project, and firing on them put offers context
# and a server instruction into unrelated sessions.

# Sets PROMPT from the stdin payload (jq, or an escape-aware fallback without it)
. "${0%/*}/_read-prompt.sh"
# Background task / subagent notifications arrive as prompts too: skip them
. "${0%/*}/_skip-task-notification.sh"
# Defines strip_self_refs (removes lt-offers / lt-showroom / plugins/lt-* mentions)
. "${0%/*}/_strip-self-refs.sh"

CONTEXT=""
RAW_LOWER=$(printf '%s' "$PROMPT" | tr '[:upper:]' '[:lower:]')
# Every keyword check below runs on the prompt with the marketplace's own plugin names
# removed, so only what the user actually wrote counts.
PROMPT_LOWER=$(strip_self_refs "$RAW_LOWER")

# ── Offers-domain intent ──
# "offer" alone is also an English verb ("the API offers pagination"), so it counts only
# as a noun: after an article, possessive or business qualifier, after a verb that
# creates or edits one, or as the head of an offer-specific compound.
DOMAIN_RE='angebot'
DOMAIN_RE="$DOMAIN_RE|(^|[^a-z])(an?|the|new|our|my|your|client|customer|sales|commercial|business|draft|existing|published)[[:space:]]+offers?([^a-z]|$)"
DOMAIN_RE="$DOMAIN_RE|(^|[^a-z])(this|that|each|every|which)[[:space:]]+offer([^a-z]|$)"
DOMAIN_RE="$DOMAIN_RE|(^|[^a-z])(create|draft|write|send|prepare|update|edit|publish|duplicate|generate)[[:space:]]+offers?([^a-z]|$)"
DOMAIN_RE="$DOMAIN_RE|(^|[^a-z])offers?[- ](page|link|pdf|template|document|platform|analytics|statistics|stats)"
DOMAIN_RE="$DOMAIN_RE|offers-api|angebote\\.lenne|(^|[^a-z-])(pricing-table|global-ref|rich-component|html-embed)([^a-z-]|$)"

# ── Concept-folder intent ──
# Only the compound "Konzeptmappe(n)" and the concept domain itself, not a host that merely
# ends in it.
CONCEPT_RE='konzeptmappe|(^|[^a-z0-9-])konzept\.lenne'

INTENT=0
CONCEPT_INTENT=0
# The plugin's own slash commands. Checked on the raw prompt because strip_self_refs
# removes "lt-offers"; only an invocation at the start counts, not a mention.
case "${RAW_LOWER#"${RAW_LOWER%%[![:space:]]*}"}" in
  /lt-offers:offers:concept*) CONCEPT_INTENT=1 ;;
  /lt-offers:*) INTENT=1 ;;
esac
if [ "$INTENT" -eq 0 ] && printf '%s\n' "$PROMPT_LOWER" | grep -qE "$DOMAIN_RE"; then
  INTENT=1
fi
if [ "$CONCEPT_INTENT" -eq 0 ] && printf '%s\n' "$PROMPT_LOWER" | grep -qE "$CONCEPT_RE"; then
  CONCEPT_INTENT=1
fi

if [ "$INTENT" -eq 1 ] || [ "$CONCEPT_INTENT" -eq 1 ]; then

  # One MCP server for every tenant: the tenant is bound to the connection on the consent
  # page when the server is authorized, so the hint names the server and where the tenant
  # is chosen, and asks Claude to name that tenant before it writes: a forgotten switch back
  # from a presentation tenant, or a sign-in in another session, changes the tenant silently.
  # A "demo" in the prompt changes neither.
  SERVER_HINT="Use the **offers-api** MCP server (https://api.angebote.lenne.tech/mcp). It works in the tenant chosen on the consent page when the server was authorized; to work in another tenant, re-authorize the server in /mcp and choose that tenant. Before the first write, name that tenant to the user (list_my_tenants marks it with current: true)."

  if [ "$INTENT" -eq 1 ] && [ "$CONCEPT_INTENT" -eq 1 ]; then
    CONTEXT="Offer and concept-folder keywords detected. ${SERVER_HINT} Use the creating-concepts skill for the concept folder (Konzeptmappe) and the creating-offers skill for the offer."
  elif [ "$CONCEPT_INTENT" -eq 1 ]; then
    CONTEXT="Concept-folder keywords detected. ${SERVER_HINT} Use the creating-concepts skill for creating and managing concept folders (Konzeptmappen)."
  else
    CONTEXT="Offer-related keywords detected. ${SERVER_HINT} Use the creating-offers skill for creating and managing offers."
  fi
fi

# ── Emit structured hookSpecificOutput JSON (consistent with other detect scripts) ──
if [ -n "$CONTEXT" ]; then
  if command -v jq >/dev/null 2>&1; then
    jq -n --arg ctx "$CONTEXT" '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $ctx}}'
  else
    escaped=$(printf '%s' "$CONTEXT" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')
    printf '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"%s"}}\n' "$escaped"
  fi
fi

exit 0
