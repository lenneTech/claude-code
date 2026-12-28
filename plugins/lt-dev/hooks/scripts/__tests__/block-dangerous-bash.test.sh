#!/bin/bash
# Tests for hooks/scripts/block-dangerous-bash.sh — the rules must hold for the Bash and
# the PowerShell tool alike (both send tool_input.command), with and without jq.
#
# Run: bash hooks/scripts/__tests__/block-dangerous-bash.test.sh
#
# Exits 0 on success, prints failures on stdout.

set -u

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="$SCRIPT_DIR/block-dangerous-bash.sh"

PASS=0
FAIL=0

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

# A PATH without jq, so the grep/sed fallback runs. That fallback is what a bare Git Bash
# on Windows gets, and a broken fallback would silently switch every rule off.
NOJQ_BIN="$TMP_ROOT/nojq-bin"; mkdir -p "$NOJQ_BIN"
for t in awk cat grep head sed tr; do
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v "$t")" > "$NOJQ_BIN/$t"
  chmod +x "$NOJQ_BIN/$t"
done

# JSON.stringify escapes backslashes and quotes the way the harness does.
payload() {
  node -e 'const [, tool, command] = process.argv; process.stdout.write(JSON.stringify({ tool_name: tool, tool_input: { command } }))' "$1" "$2"
}

# The rule on broad kills knows the user's own name; a fixed one keeps the cases the same everywhere.
export USER=somebody

# The payload is built before the pipe starts: hooks read stdin for at most 2 s, and a slow node start on a busy runner made the hook read nothing (windows-latest, v8.27.2 tag run, 2026-10-19).
run_hook()      { local p; p=$(payload "$1" "$2"); printf "%s" "$p" | CLAUDE_SKIP_DANGEROUS_BASH_CHECK= bash "$HOOK" 2>/dev/null; }
run_hook_nojq() { local p; p=$(payload "$1" "$2"); printf "%s" "$p" | CLAUDE_SKIP_DANGEROUS_BASH_CHECK= PATH="$NOJQ_BIN" "$BASH" "$HOOK" 2>/dev/null; }

expect() {
  # $1 = deny|allow, $2 = hook output, $3 = label
  local want="$1" out="$2" label="$3" got=allow
  echo "$out" | grep -q '"permissionDecision":"deny"' && got=deny
  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1)); echo "  ✓ $label"
  else
    FAIL=$((FAIL + 1)); echo "  ✗ $label (expected $want, got $got)"
    echo "    output: $out"
  fi
}

echo "Bash tool"
expect deny  "$(run_hook Bash 'rm -rf /')"   'rm -rf / is denied'
expect allow "$(run_hook Bash 'git status')" 'a harmless command is allowed'

echo "Bash tool: force push to main/master"
expect deny  "$(run_hook Bash 'git push -f origin main')"                     '-f before the branch'
expect deny  "$(run_hook Bash 'git push origin main --force')"                '--force after the branch'
expect deny  "$(run_hook Bash 'git push --force-with-lease origin master')"   '--force-with-lease to master'
expect deny  "$(run_hook Bash 'git push -uf origin main')"                    'f inside a bundled short-flag cluster'
# `-f` used to match as a substring, so any long option starting with f tripped the rule. The
# lt-monorepo release recipe's own `git push --follow-tags origin main` was refused that way.
expect allow "$(run_hook Bash 'git push --follow-tags origin main')"          '--follow-tags before the branch'
expect allow "$(run_hook Bash 'git push origin main --follow-tags')"          '--follow-tags after the branch'
expect allow "$(run_hook Bash 'git push --force-with-lease origin feature/x')" 'force-with-lease on a feature branch'
# A token boundary is more than whitespace. The substring rule denied each of these, and a
# whitespace-only boundary let them through.
expect deny  "$(run_hook Bash 'git push origin main --force; echo done')"      'a separator right after the flag'
expect deny  "$(run_hook Bash '(cd repo && git push origin main -f)')"         'a closing parenthesis right after the flag'
expect deny  "$(run_hook Bash 'bash -c "git push origin main --force"')"       'a closing quote right after the flag'
expect deny  "$(run_hook Bash 'git push "--force" origin main')"               'a quoted flag'
expect allow "$(run_hook Bash 'git push origin main --follow-tags;')"          '--follow-tags followed by a separator'
expect allow "$(run_hook Bash 'git push origin main && rm -rf dist')"          'a flag of the next command is not a push flag'

echo "PowerShell tool: the shared rules apply"
expect deny  "$(run_hook PowerShell 'git push --force origin main')" 'force push to main is denied'
expect deny  "$(run_hook PowerShell 'if ($ok) { git push origin main --force}')" 'a closing brace right after the flag'
expect deny  "$(run_hook PowerShell 'docker system prune -a')"       'docker system prune -a is denied'
expect allow "$(run_hook PowerShell 'Get-ChildItem -Recurse src')"   'a harmless command is allowed'

echo "PowerShell tool: recursive delete of a drive root or home"
expect deny  "$(run_hook PowerShell 'Remove-Item -Recurse -Force $HOME')"  'Remove-Item -Recurse $HOME'
expect deny  "$(run_hook PowerShell 'Remove-Item C:\ -Recurse -Force')"    'path before the flag (C:\)'
expect deny  "$(run_hook PowerShell "Remove-Item -Recurse -Force 'C:\\'")" 'quoted drive root'
expect deny  "$(run_hook PowerShell 'rm -r -fo ~')"                        'alias rm -r ~'
expect deny  "$(run_hook PowerShell 'ri $env:USERPROFILE -Recurse')"       'alias ri on $env:USERPROFILE'
expect allow "$(run_hook PowerShell 'Remove-Item -Recurse -Force .\dist')" 'a relative directory is allowed'
expect allow "$(run_hook PowerShell 'Remove-Item -Recurse -Force $HOME\project\node_modules')" 'a directory below home is allowed'
expect allow "$(run_hook PowerShell 'Get-ChildItem -Recurse C:\; Remove-Item .\tmp.txt')"     'flag and root path in different statements'

echo "without jq (grep/sed fallback)"
expect deny  "$(run_hook_nojq PowerShell 'git push -f origin main')"                  'force push is denied'
expect deny  "$(run_hook_nojq Bash 'bash -c "git push origin main --force"')"         'escaped quotes around a force push'
expect deny  "$(run_hook_nojq PowerShell 'Remove-Item -Recurse -Force C:\')"          'drive root behind a JSON-escaped backslash'
expect allow "$(run_hook_nojq PowerShell 'Remove-Item -Recurse -Force C:\work\dist')" 'a Windows project path is allowed'
expect deny  "$(run_hook_nojq Bash 'echo "x" && rm -rf ~')"                           'escaped quotes do not hide rm -rf ~'

echo "Broad process kills are denied"
# Never run these commands: they only travel to the hook as JSON.
while IFS= read -r cmd; do
  [ -n "$cmd" ] && expect deny "$(run_hook Bash "$cmd")" "$cmd"
done <<'CASES'
pkill -f "nuxt dev" -u $USER
pkill -f "nuxt dev" -9
pkill "nuxt dev" -f
pkill -f myserver --signal KILL
pkill
pkill -f ""
pkill -f ".*"
pkill -f dev
pkill -u $USER
pkill -u "$USER" node
pkill -f $USER
pkill -f "$HOME"
pkill -f "${HOME}/"
pkill -f somebody
pkill -f /Users/somebody
pkill -f /tmp/
pkill -f "$PATTERN"
pkill node
pkill -9 -f node
pkill -KILL -f 'claude'
pkill -fi Claude
pkill -f python3
pkill -f "node .*"
pkill -f "nuxt dev|node"
pkill -f "(node|claude)"
pkill -f /opt/homebrew/bin/node
pkill -f "Google Chrome"
pkill -v -f "nuxt dev"
pkill -P 1
pkill java docker
command /usr/bin/pkill mongod
sudo pkill -9 ssh
sudo -u root pkill zsh
FOO=1 nohup pkill bash
killall node
killall -9 "Google Chrome"
killall -u $USER
killall myserver -9
killall -m .
cd app && pkill -f node; echo done
if true; then pkill node; fi
(sleep 1; pkill node)
pkill node &
pkill -f node 2>/dev/null || true
echo "stopped $(pkill node)"
echo `pkill node`
bash -c "pkill -f node"
bash -lc 'pkill -f "nuxt dev" -u $USER'
eval "pkill node"
trap 'pkill -f node' EXIT
ssh -p 22 host 'pkill -f node'
pgrep node | xargs kill
pgrep -f node | xargs -r kill -9
pgrep -f "nuxt dev" -u $USER | xargs kill
pgrep node | head -5 | xargs -n 1 kill
ps aux | grep node | grep -v grep | awk '{print $2}' | xargs kill -9
echo node | xargs pkill
kill $(pgrep node)
kill -9 "$(pgrep -f claude)"
kill `pgrep node`
kill $(ps aux | grep node | awk '{print $2}')
PIDS=$(pgrep -f node); kill -9 $PIDS
PIDS=$(pgrep -f node); echo "$PIDS" | xargs kill -9
PIDS=$(pgrep -f node); printf '%s\n' $PIDS | xargs kill
echo $(pgrep node) | xargs kill
ps aux | awk '/node/ {print $2}' | xargs kill -9
ps aux | awk '/[n]ode/ && !/grep/ {print $2}' | xargs kill -9
ps -eo pid,args | awk '$2 ~ /node/ {print $1}' | xargs kill
kill -9 $(ps aux | awk '/node/ {print $2}')
ps aux | awk '{print $2}' | xargs kill
ps aux | awk 'NR>1 {print $2}' | xargs kill
ps aux | grep -v grep | awk '{print $2}' | xargs kill
ps -u $USER -o pid= | xargs kill
ps -U somebody -o pid= | xargs kill
ps -axo pid= | xargs kill
kill $(ps -A -o pid=)
for p in $(pgrep node); do kill "$p"; done
pgrep node | while read -r p; do kill $p; done
kill -1
kill -9 -1
kill -- -1
kill -s TERM -1
kill -TERM -1
CASES
expect deny "$(run_hook Bash $'bash <<\'EOF\'\npkill -f node\nEOF')"              'a heredoc fed to a shell'
expect deny "$(run_hook Bash $'cat <<\'EOF\' | sh\npkill -f node\nEOF')"          'a heredoc piped to a shell'
expect deny "$(run_hook Bash $'cat <<EOF\n$(pkill -f node)\nEOF')"                'a substitution inside an unquoted heredoc'
expect deny "$(run_hook Bash $'cat <<\'EOF\' > notes\nit\'s text\nEOF\npkill node')" 'a kill after a heredoc'
expect deny "$(run_hook Bash $'pkill \\\n  -f node')"                             'a line continuation'
expect deny "$(run_hook PowerShell 'pkill -f node')"                              'the PowerShell tool'
expect deny "$(run_hook_nojq Bash 'pkill -f "nuxt dev" -u $USER')"                'without jq'
LONG=$(printf 'some text line\n%.0s' $(seq 1 2000))
expect deny "$(run_hook Bash "cat > a.md <<'EOF'
$LONG
EOF
pkill -f node")"                                                                  'a kill after a heredoc of 2000 lines'
COUNT_BIN="$TMP_ROOT/count-bin"; mkdir -p "$COUNT_BIN"
printf '#!/bin/sh\necho x >> "%s"\nexec "%s" "$@"\n' "$TMP_ROOT/greps" "$(command -v grep)" > "$COUNT_BIN/grep"; chmod +x "$COUNT_BIN/grep"
PATH="$COUNT_BIN:$PATH" run_hook Bash "cat > a.md <<'EOF'
$LONG
EOF" >/dev/null
GREPS=$(wc -l < "$TMP_ROOT/greps")
[ "$GREPS" -gt 0 ] && [ "$GREPS" -lt 60 ] && expect allow "" '2000 lines start no process per line' || expect deny "" '2000 lines start no process per line'
run_hook Bash 'pkill node' | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const r=JSON.parse(s).hookSpecificOutput.permissionDecisionReason;process.exit(/PID/.test(r)&&/pgrep -fl/.test(r)&&/before the pattern/.test(r)?0:1)})' \
  && expect allow "" 'the message is valid JSON and names the way out' || expect deny "" 'the message is valid JSON and names the way out'

echo "Narrow kills and mere mentions are allowed"
while IFS= read -r cmd; do
  [ -n "$cmd" ] && expect allow "$(run_hook Bash "$cmd")" "$cmd"
done <<'CASES'
pkill -f "nuxt dev"
pkill -f "nest start"
pkill -f "build --watch"
pkill -f "pnpm build --watch"
pkill -f "@angular/cli/bin/ng.js serve"
pkill -f "[n]uxt dev"
pkill -f "nuxt dev" 2>/dev/null || true
pkill -f "nuxt dev" >/dev/null 2>&1; echo done
pkill -f "nuxt dev" & wait
pkill -9 -u $USER -f "nuxt dev"
pkill --signal TERM -f "nuxt dev"
pkill -u501 -f "nuxt dev"
pkill -f "$PWD/dist/main.js"
pkill -f -- "--port 3000"
pkill -f "port 27917"
pkill -f 58802
pkill -f "$T/x.mjs"
pkill -f "/p.mjs$"
pkill -f /tmp/run-1/
pkill -x yes
pkill -P $$
pkill -P $$ node
pkill -F server.pid
pkill --help
killall Dock
killall mds mds_stores
kill 12345
kill -9 12345
kill -1 12345
kill -- -12345
kill "$!"
kill "$(cat datei.pid)"
kill $(lsof -ti :3000)
kill $(pgrep -f "nuxt dev")
kill $(pgrep -P 12345)
lsof -ti :3000 | xargs kill
pgrep -f "nest start" | xargs kill
ps aux | grep node | grep my-project | awk '{print $2}' | xargs kill
kill $(ps aux | grep node | grep my-project | awk '{print $2}')
kill $(ps aux | grep my-project | awk '{print $2}')
ps aux | awk '/my-project/ {print $2}' | xargs kill
ps aux | awk '/node/ && /my-project/ {print $2}' | xargs kill
ps aux | awk '/my-project\/dist/ {print $2}' | xargs kill
ps -eo pid,ppid | awk '$2 == 123 {print $1}' | xargs kill
ps -eo pid,ppid | awk -v p="$PARENT" '$2 == p {print $1}' | xargs kill
kill $(ps -o pid= -g $PGID)
kill $(ps -o pid= --ppid 123)
ps -p 123 -o pid= | xargs kill
ps -eo pid,args | node pick.mjs my-project | xargs kill
ps -eo pid,args | while read -r pid args; do case "$args" in *my-project*) kill "$pid";; esac; done
for p in $(ps -eo pid=); do if mine "$p"; then kill "$p"; fi; done
echo "$PID" | xargs kill
PID=$(cat x.pid); echo "stopping $PID"; kill "$PID"
PIDS=$(pgrep node); echo "$PIDS"; kill 12345
ps aux | awk '{print $2}' | head
SERVER=$(cat x.pid); PIDS=$(pgrep node); kill $SERVER
pgrep -fl node
pgrep node | wc -l
git commit -m "fix: never run pkill -f node -u $USER"
git commit -m 'docs: pkill node; killall node'
echo "pkill node"
echo 'a; pkill node'
grep -rn pkill plugins/lt-dev
grep -E "killall node|pkill node" file | head
rg "kill -1" docs
command -v pkill
man killall
ls # pkill node
echo $((1 << 2)); echo "kill -9 -1"
docker exec web pkill node
CASES
expect allow "$(run_hook Bash $'git commit -F - <<\'EOF\'\nfix: it\'s bad\n\npkill -f node\nkill -9 -1\nEOF')"          'a commit message in a heredoc'
expect allow "$(run_hook Bash $'git commit -m "$(cat <<\'EOF\'\ndon\'t (ever:\npkill -f node\nEOF\n)"\ngit status')"  'a commit message from a heredoc in a substitution'
expect allow "$(run_hook Bash $'cat > stop.md <<EOF\npkill -f node\nEOF')"                                           'a file written from a heredoc'
expect allow "$(run_hook Bash $'bash x.sh\ncat > stop.md <<\'EOF\'\npkill -f node\nEOF')"                                 'a heredoc after an unrelated shell call'
expect allow "$(run_hook_nojq Bash 'pkill -f "nuxt dev"')"                                                           'a narrow kill without jq'

echo ""
echo "─────────────────────────────────────────"
echo "Total: $((PASS + FAIL)) | Passed: $PASS | Failed: $FAIL"
[ "$FAIL" -gt 0 ] && exit 1 || exit 0
