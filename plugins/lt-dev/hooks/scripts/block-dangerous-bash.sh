#!/bin/bash
# PreToolUse hook: Block dangerous shell commands in lenne.tech projects
# Uses permissionDecision to deny destructive operations
#
# Registered for the Bash AND the PowerShell tool. Both send the command in
# tool_input.command, so every rule below applies to either. On Windows, Claude
# routes shell commands through PowerShell wherever that tool is enabled; a
# Bash-only matcher let them pass every rule unchecked.
#
# Opt-out: CLAUDE_SKIP_DANGEROUS_BASH_CHECK=1

[ "${CLAUDE_SKIP_DANGEROUS_BASH_CHECK:-0}" = "1" ] && exit 0

# Read hook input from stdin, time-limited (see _read-stdin.sh)
. "${0%/*}/_read-stdin.sh"
read_hook_input 2
INPUT=$HOOK_INPUT

# Extract the command with a jq-free fallback, matching protect-files.sh and the
# circuit-breaker scripts. This blocklist is the one hook where an unavailable jq
# would be silently catastrophic: `jq -r` alone leaves COMMAND empty, the guard
# below exits 0, and every rule here (rm -rf, force-push to a base branch,
# git reset --hard, sudo rm, chmod 777) stops applying with nothing on screen to
# say so. A stripped-down CI or container image without jq is enough to trigger it.
if command -v jq &>/dev/null; then
  COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty')
else
  COMMAND=$(echo "$INPUT" | tr -d '\n' | grep -o '"command"[[:space:]]*:[[:space:]]*"\(\\.\|[^"\\]\)*"' | head -1 | sed 's/.*"command"[[:space:]]*:[[:space:]]*"//;s/"$//')
  # Unescape the JSON string so the patterns below match what will actually run.
  COMMAND=$(printf '%b' "${COMMAND//\\\"/\"}")
fi

[ -z "$COMMAND" ] && exit 0

deny() {
  echo "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"$1\"}}"
  exit 0
}

# ── Filesystem destruction ──
echo "$COMMAND" | grep -qE 'rm\s+(-[rfR]+\s+)?(/\s|/\*|/\s*$|~/\s|~/\*|~/?\s*$|\$HOME)' \
  && deny "Blocked: rm -rf on root or home directory is too dangerous."

# PowerShell spells recursive deletion differently: `Remove-Item -Recurse -Force $HOME`
# or `rm -r -fo C:\` never matches the rule above. Checked per statement, so a harmless
# -Recurse in one statement cannot combine with a root path in another. PowerShell is
# case-insensitive, hence the lowercasing; quotes are dropped so 'C:\' matches like C:\.
# One grep picks the delete statements first, so a long heredoc starts no process per line.
while IFS= read -r stmt; do
  echo "$stmt" | grep -qE '[[:space:]]-r[a-z]*([[:space:]:]|$)' || continue
  echo "$stmt" | grep -qE '(^|[[:space:]=,])(([a-z]:|~|\$home|\$env:(userprofile|homedrive|systemdrive))[\/]?\*?|[\/]\*?)([[:space:],)]|$)' \
    && deny "Blocked: recursive delete of a drive root or home directory is too dangerous."
done <<< "$(printf '%s\n' "$COMMAND" | tr -d "\"'" | tr '[:upper:]' '[:lower:]' | tr ';|&' '\n\n\n' \
  | grep -E '(^|[^a-z0-9-])(remove-item|ri|rm|rmdir|rd|del|erase)[[:space:]]')"

# ── Broad process kills ──
# Several sessions, Docker and the browser share one user account, so a kill by a broad pattern ends
# all of them. BSD pkill (macOS) also reads every option after the first pattern as another pattern:
# in `pkill -f <pattern> -u $USER` the user name matched the path of nearly every process.
# _broad-kill.awk reads the command as a shell would, so a commit message that mentions pkill passes.
if [[ "$COMMAND" == *kill* ]]; then
  REASON=$(printf '%s\n' "$COMMAND" | LC_ALL=C awk -f "${0%/*}/_broad-kill.awk" 2>/dev/null)
  [ -n "$REASON" ] \
    && deny "Blocked: this kill can end foreign processes (other sessions, Docker, the browser): $REASON. Note the PID when you start a process and end only that one (kill <pid>), or read the matches of pgrep -fl first and use a full command line as the pattern. Options always go before the pattern."
fi

# ── Git destruction ──
# The force flag must be a whole token: `--force…` or a short-flag cluster containing f (-f, -uf).
# Matched as a bare substring, `-f` also hit --follow-tags and blocked the release recipe's push.
# A token ends at any character that cannot continue a flag, not only at whitespace: in
# `--force; echo`, `(cd x && git push origin main -f)`, `bash -c "… --force"` or PowerShell's
# `{ … --force}` the flag is followed by a separator, a bracket or a quote, and the substring rule
# denied every one of them. Checked per statement with quotes and escapes dropped, as the
# PowerShell rule above does, so a flag in a later command cannot pair with this push.
FORCE_FLAG='(--force[a-z-]*(=[^[:space:]]*)?|-[a-zA-Z]*f[a-zA-Z]*)'
FLAG_END='([^a-zA-Z0-9_-]|$)'
printf '%s\n' "$COMMAND" | tr -d "\"'\\\\\`" | tr ';|&()<>' '\n\n\n\n\n\n\n' | grep -qE "git[[:space:]]+push[[:space:]]+(.*[[:space:]])?${FORCE_FLAG}[[:space:]]+(.*[[:space:]])?(main|master)\b|git[[:space:]]+push[[:space:]]+(.*[[:space:]])?(main|master)[[:space:]]+(.*[[:space:]])?${FORCE_FLAG}${FLAG_END}" \
  && deny "Blocked: Force push to main/master is not allowed. Use --force-with-lease on feature branches."

echo "$COMMAND" | grep -qE 'git\s+reset\s+--hard\s*$' \
  && deny "Blocked: git reset --hard without target discards all changes. Specify a commit hash."

echo "$COMMAND" | grep -qE 'git\s+clean\s+-[a-z]*f[a-z]*d' \
  && deny "Blocked: git clean -fd removes untracked files permanently. Use git stash instead."

# ── Database destruction ──
echo "$COMMAND" | grep -qiE 'drop\s+(database|collection)|db\.dropDatabase|mongosh.*--eval.*drop' \
  && deny "Blocked: Database drop commands require manual confirmation."

# ── Docker destruction ──
echo "$COMMAND" | grep -qE 'docker\s+system\s+prune\s+-a' \
  && deny "Blocked: docker system prune -a removes all unused images and volumes. Use selective cleanup."

echo "$COMMAND" | grep -qE 'docker\s+volume\s+rm\s+.*mongo|docker\s+volume\s+prune' \
  && deny "Blocked: Removing MongoDB volumes destroys data. Use docker compose down without -v."

# ── Permission escalation ──
echo "$COMMAND" | grep -qE 'chmod\s+777\s' \
  && deny "Blocked: chmod 777 is a security risk. Use least-privilege permissions (644 for files, 755 for dirs)."

echo "$COMMAND" | grep -qE 'sudo\s+rm|sudo\s+chmod|sudo\s+chown.*/' \
  && deny "Blocked: sudo with destructive operations requires manual confirmation."

# ── Secret exposure ──
echo "$COMMAND" | grep -qE 'cat\s+\.env\s*$|cat\s+\.env\s*\|' \
  && deny "Blocked: Printing .env to stdout may expose secrets in logs. Use grep for specific vars."

# ── Code injection vectors ──
echo "$COMMAND" | grep -qE '\beval\s+"?\$\{?(COMMAND|INPUT|ARG|PARAM|QUERY|USER|DATA|BODY|PAYLOAD)\b' \
  && deny "Blocked: eval with user-controlled variable expansion is a code injection risk. Use explicit commands."

echo "$COMMAND" | grep -qE '\bsource\s+/dev/stdin|\.\s+/dev/stdin' \
  && deny "Blocked: Sourcing from stdin can execute injected code."

echo "$COMMAND" | grep -qE 'bash\s+-c\s+"?\$\{?(COMMAND|INPUT|ARG|PARAM|QUERY|USER|DATA|BODY|PAYLOAD)\b' \
  && deny "Blocked: bash -c with user-controlled variable expansion is a code injection risk. Use explicit commands."

# ── System file tampering ──
echo "$COMMAND" | grep -qE '>\s*/etc/|>>\s*/etc/|>\s*/usr/' \
  && deny "Blocked: Writing to system directories requires manual confirmation."

exit 0
