#!/bin/bash
# Tests for scripts/disk-audit.sh, scripts/disk-clean.sh, scripts/disk-guards.sh and the guards.
#
# Hermetic: HOME is a temp directory, and docker, pnpm, ps, lsof, launchctl, mongosh, npm,
# pgrep, osascript and xcrun are stubs earlier on PATH. The tests therefore assert the DECISIONS —
# what counts as stale, in use, safe to lose, still referenced — not this machine's state.
# Those decisions are the point: every one of them was got wrong by hand at least once while
# the cleanup these scripts encode was done interactively (2026-10-02).
#
# Run: bash scripts/__tests__/disk-cleanup.test.sh

set -u

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"

# The scripts are Unix tools (lsof, ps, launchctl): there is nothing to test on Windows.
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) echo "skipped: disk-cleanup scripts are macOS/Linux only"; exit 0 ;; esac
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; [ -n "${2:-}" ] && printf '    %s\n' "$2"; }
assert_line()    { printf '%s\n' "$1" | grep -qE "$2" && ok "$3" || fail "$3" "no line matching: $2"; }
assert_no_line() { printf '%s\n' "$1" | grep -qE "$2" && fail "$3" "unexpected line matching: $2" || ok "$3"; }
assert_exists()  { [ -e "$1" ] && ok "$2" || fail "$2" "missing: $1"; }
assert_missing() { [ -e "$1" ] && fail "$2" "still present: $1" || ok "$2"; }
debug()          { [ -n "${DISK_TEST_DEBUG:-}" ] && printf '%s\n' "--- $1" "$2" >&2; return 0; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
STUB="$TMP/bin"
mkdir -p "$HOME" "$STUB"
: > "$TMP/ps.txt"; : > "$TMP/cwd.txt"; : > "$TMP/calls.txt"

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$STUB/$1"; chmod +x "$STUB/$1"; }
stub node 'exit 0'
stub npx 'exit 0'
stub ps "cat '$TMP/ps.txt'"
stub lsof "case \"\$*\" in *cwd*) sed 's/^/n/' '$TMP/cwd.txt' ;; *) exit 1 ;; esac"
stub pgrep 'exit 1'
# mds-hung makes mdls block like a hung Spotlight; the restart (osascript, as sudo wants a password) clears it.
stub mdls "[ -f '$TMP/mds-hung' ] && exec sleep 20; exit 0"
stub sudo 'exit 1'
stub osascript "case \"\$*\" in *'killall mds'*) echo spotlight-restart >> '$TMP/calls.txt'; [ -f '$TMP/dialog-cancelled' ] && exit 1; rm -f '$TMP/mds-hung' ;; esac; exit 0"
export LT_SPOTLIGHT_TIMEOUT=1
export LT_DISK_TMP_ROOT="$TMP/none"   # never size the real /tmp
export LT_DISK_LOAD=1                # nor depend on how busy this machine is
# The real `xcrun simctl` lists this machine's simulators and starts the simulator service:
# 2.8 s on a warm Mac; on a cold macos-latest runner the audit call that ran it took 31 s.
stub xcrun 'exit 0'
stub npm "echo \"npm \$*\" >> '$TMP/calls.txt'"
stub mongosh "echo \"mongosh \$*\" >> '$TMP/calls.txt'"
stub launchctl "echo \"launchctl \$*\" >> '$TMP/calls.txt'; case \"\$1\" in print) [ ! -f '$TMP/running' ] || echo 'state = running'; [ -f '$TMP/loaded' ] ;; print-disabled) cat '$TMP/disabled.txt' 2>/dev/null ;; esac"
stub pnpm "case \"\$*\" in
  'store path') echo \"\$HOME/Library/pnpm/store/v11\" ;;
  'store prune') echo 'Removed 3 files (1 MB)'; echo pruned >> '$TMP/calls.txt' ;;
  '--version') echo 11.0.0 ;;
esac"
# curl: Docker Hub's token and manifest endpoints; digests in gone.txt are no longer served.
stub curl "url=\"\${@: -1}\"
case \"\$url\" in
  https://auth.docker.io/token*) echo '{\"token\":\"t0k\"}' ;;
  https://registry-1.docker.io/v2/*/manifests/*)
    ref=\"\${url#https://registry-1.docker.io/v2/}\"; ref=\"\${ref%/manifests/*}@\${ref##*/}\"; ref=\"\${ref#library/}\"
    case \" \$* \" in *' -I '*) echo \"hub HEAD \$ref\" >> '$TMP/calls.txt' ;; esac
    [ -z \"\${PULL_AFTER_PROOF:-}\" ] || echo '/usr/local/bin/docker pull x' > '$TMP/ps.txt'
    case \" \$* \" in *' -fsS '*) ;; *) exit 0 ;; esac   # without -f curl exits 0 on a 404
    ! grep -qxF \"\$ref\" '$TMP/docker/gone.txt' 2>/dev/null ;;
  *) exit 6 ;;
esac"
# docker: answers from fixture files; DOCKER_DOWN=1 simulates a stopped daemon.
stub docker "f='$TMP/docker'
case \"\$*\" in
  info) [ \"\${DOCKER_DOWN:-0}\" = 0 ] ;;
  'info --format'*) cat \"\$f/driver.txt\" 2>/dev/null ;;
  *org.testcontainers*) cat \"\$f/testcontainers.txt\" 2>/dev/null ;;
  image\ inspect*|image\ rm*) exec bash '$TMP/docker-image.sh' \"\$@\" ;;
  manifest\ inspect*) [ -z \"\${REGISTRY_HANGS:-}\" ] || { trap '' ALRM; sleep 30; }; echo \"docker \$*\" >> '$TMP/calls.txt'
    ! grep -qxF \"\$3\" \"\$f/gone.txt\" 2>/dev/null ;;
  'system df') cat \"\$f/df.txt\" ;;
  'system df -v') cat \"\$f/df-v.txt\" ;;
  'ps -aq') cut -f1 \"\$f/containers.txt\" ;;
  ps\ -a*) cat \"\$f/stopped.txt\" ;;
  *'{{.Image}}'*) for c in \"\${@:4}\"; do awk -F'\t' -v k=\"\$c\" '\$1 == k {print \$2}' \"\$f/containers.txt\"; done ;;
  images*) case \"\$*\" in *-q*) cut -f1 \"\$f/images.txt\" ;; *) cat \"\$f/images.txt\" ;; esac ;;
  *State.FinishedAt*) awk -F'\t' -v k=\"\${@: -1}\" '\$1 == k {print \$2}' \"\$f/finished.txt\" ;;
  *State.Status*) awk -F'\t' -v k=\"\${@: -1}\" '\$1 == k {print \$2}' \"\$f/status.txt\" ;;
  'volume ls -qf dangling=true') cat \"\$f/dangling.txt\" ;;
  builder\ prune*) echo \"docker \$*\" >> '$TMP/calls.txt'; echo \$\$ > '$TMP/prune.pid'
    [ -z \"\${PRUNE_SLEEP:-}\" ] || { sleep \"\$PRUNE_SLEEP\"; echo prune-finished >> '$TMP/calls.txt'; } ;;
  *) echo \"docker \$*\" >> '$TMP/calls.txt' ;;
esac"
# `docker image inspect` / `image rm` for the image guard: rows of image.txt are
# id, Identity JSON, RepoDigests count, size, tag count, created, tags, digests. A removed id goes to removed.txt;
# an id in refuse.txt is refused the way the daemon refuses an image a container uses.
cat > "$TMP/docker-image.sh" <<'EOS'
f="$(dirname "$0")/docker"
case "$2" in
  inspect)
    if [ "$4" = '{{.Id}}' ]; then
      grep -qF " $5 " "$f/moved.txt" 2>/dev/null && { echo sha256:freshbuild; exit 0; }
      awk -F'\t' -v r="$5" '{ n = split($7 " " $8, a, " "); for (k = 1; k <= n; k++) if (a[k] == r) { print $1; exit } }' "$f/image.txt"
    elif [ "$4" = '{{join .RepoDigests " "}}' ]; then
      awk -F'\t' -v k="$5" '$1 == k { print $8 }' "$f/image.txt"
    elif [ "$3" = -f ]; then
      case "$4" in *Identity*) [ "${IDENTITY_UNSUPPORTED:-0}" = 1 ] && { echo 'template: cannot evaluate field Identity' >&2; exit 1; } ;; esac
      for i in "${@:5}"; do
        grep -qxF "$i" "$f/removed.txt" 2>/dev/null && continue
        awk -F'\t' -v k="$i" -v fmt="$4" 'BEGIN { OFS = "\t" } $1 == k { if (fmt !~ /Identity/) $2 = "null"; print }' "$f/image.txt"
      done
    else
      grep -qxF "$3" "$f/removed.txt" 2>/dev/null && exit 1
      cut -f1 "$f/image.txt" | grep -qxF "$3"
    fi ;;
  rm)
    echo "docker image rm ${*:3}" >> "$(dirname "$0")/calls.txt"
    for r in "${@:3}"; do
      id="$(awk -F'\t' -v r="$r" '{ n = split($7 " " $8, a, " "); for (k = 1; k <= n; k++) if (a[k] == r) { print $1; exit } }' "$f/image.txt")"
      [ -n "$id" ] || continue
      if grep -qxF "$id" "$f/refuse.txt" 2>/dev/null; then
        echo "Error response from daemon: conflict: unable to remove repository reference \"$r\" (must force) - container 4f2 is using its referenced image" >&2; continue
      fi
      echo "Untagged: $r"; echo "$id" >> "$f/removed.txt"
    done ;;
esac
EOS
export PATH="$STUB:/usr/bin:/bin:/usr/sbin:/sbin"

OLD=202401010000
mkproject() {  # mkproject <dir> [old] [nolock]
  mkdir -p "$1/node_modules/pkg"
  echo '{}' > "$1/package.json"; echo x > "$1/node_modules/pkg/index.js"
  [ "${3:-}" = nolock ] || echo 'lockfileVersion: 9' > "$1/pnpm-lock.yaml"
  if [ "${2:-}" = old ]; then for f in "$1/package.json" "$1/pnpm-lock.yaml"; do [ -f "$f" ] && touch -t $OLD "$f"; done; fi
  return 0
}
gitc() { git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "${@:2}" >/dev/null 2>&1; }

# ---------------------------------------------------------------- fixtures
mkproject "$HOME/code/old" old
mkdir -p "$HOME/code/old/.nuxt"; touch "$HOME/code/old/.nuxt/x"
mkproject "$HOME/code/fresh"
mkproject "$HOME/code/busy" old
mkproject "$HOME/code/nolock" old nolock
echo "$HOME/code/busy" >> "$TMP/cwd.txt"

mkdir -p "$HOME/tests"
mkproject "$HOME/tests/plain" old
mkproject "$HOME/tests/local" old; git init -q "$HOME/tests/local"; echo node_modules > "$HOME/tests/local/.gitignore"; gitc "$HOME/tests/local" add -A; gitc "$HOME/tests/local" commit -m init
mkproject "$HOME/tests/dirty" old; git init -q "$HOME/tests/dirty"; echo node_modules > "$HOME/tests/dirty/.gitignore"; gitc "$HOME/tests/dirty" add -A; gitc "$HOME/tests/dirty" commit -m init; echo change > "$HOME/tests/dirty/work.txt"
git init -q --bare "$TMP/origin.git"
mkproject "$HOME/tests/clean" old; git init -q "$HOME/tests/clean"; echo node_modules > "$HOME/tests/clean/.gitignore"; gitc "$HOME/tests/clean" add -A; gitc "$HOME/tests/clean" commit -m init
gitc "$HOME/tests/clean" remote add origin "$TMP/origin.git"; gitc "$HOME/tests/clean" push origin HEAD:main

S="$HOME/Library/pnpm/store"
mkdir -p "$S/v9/links" "$S/v10/files" "$S/v11/files" "$S/v12/files"

PW="$HOME/Library/Caches/ms-playwright"
mkdir -p "$PW/chromium-100" "$PW/chromium-200" "$PW/.links" "$TMP/core"
printf '{"browsers":[{"name":"chromium","revision":"100"}]}\n' > "$TMP/core/browsers.json"
echo "$TMP/core" > "$PW/.links/abc"

echo heap > "$HOME/java_error_in_idea.hprof"
mkdir -p "$HOME/Downloads"; echo iso > "$HOME/Downloads/win.iso"; echo txt > "$HOME/notes.txt"
JB="$HOME/Library/Application Support/JetBrains"; mkdir -p "$JB/WebStorm2025.3" "$JB/WebStorm2026.1"

D="$TMP/docker"; mkdir -p "$D"
printf 'TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE\nImages          53        24        80.35GB   50.97GB (63%%)\nContainers      32        13        5.588GB   5.463GB (97%%)\nLocal Volumes   100       27        36.03GB   25.58GB (70%%)\nBuild Cache     169       0         30.15GB   21.18GB\n' > "$D/df.txt"
anon=$(printf 'a%.0s' $(seq 64))
printf 'Images space usage:\n\nREPOSITORY TAG\nx y\n\nLocal Volumes space usage:\n\nVOLUME NAME   LINKS     SIZE\ncrm_data      0         2.5GB\nlive_data     1         1GB\n%s   0   300MB\n\nBuild cache usage: 0B\n' "$anon" > "$D/df-v.txt"
printf 'c1\told_db\nc2\tfresh_db\n' > "$D/stopped.txt"
printf 'c1\t2024-01-01T00:00:00.000000000Z\nc2\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%S).0Z" > "$D/finished.txt"
printf 'old_db\texited\nrunning_db\trunning\n' > "$D/status.txt"
printf 'c1\tsha256:aaa\nc2\tsha256:aaa\n' > "$D/containers.txt"
echo '[["driver-type","io.containerd.snapshotter.v1"]]' > "$D/driver.txt"
{
  printf 'sha256:aaa\t{"Pull":[{"Repository":"docker.io/library/mongo"}]}\t1\t1572864000\t1\t2026-10-01T08:00:00Z\tmongo:8\tmongo@sha256:aaa\n'
  printf 'sha256:bbb\t{"Pull":[{"Repository":"docker.io/library/redis"}]}\t1\t524288000\t1\t2026-10-02T08:00:00Z\tredis:7\tredis@sha256:bbb\n'
  printf 'sha256:ccc\t{"Build":[{"Ref":"b1"}]}\t1\t262144000\t1\t2026-11-01T08:00:00Z\tdemo-api:local\tdemo-api@sha256:ccc\n'
  printf 'sha256:ddd\t{"Build":[{"Ref":"b0"}]}\t1\t104857600\t0\t2026-10-20T08:00:00Z\t\tdemo-api@sha256:ddd\n'
} > "$D/image.txt"
cut -f1,4 "$D/image.txt" > "$D/images.txt"
printf 'crm_data\n%s\n' "$anon" > "$D/dangling.txt"

AUDIT=(bash "$SCRIPTS/disk-audit.sh" --min-mb 0 --no-large-files --throwaway "$HOME/tests")
CLEAN=(bash "$SCRIPTS/disk-clean.sh")

# ---------------------------------------------------------------- audit
echo "disk-audit.sh"
out="$("${AUDIT[@]}")"; debug audit "$out"
assert_line    "$out" '^# disk-audit free_mb=[0-9]+ code_root=~/code' "header carries free space and code root"
assert_line    "$out" $'^node-modules:~/code/old/node_modules\tregenerable' "stale project with lockfile: regenerable"
assert_line    "$out" $'^node-modules:~/code/nolock/node_modules\tdata\t.*no lockfile' "stale project without lockfile: data"
assert_no_line "$out" 'code/fresh/node_modules' "recently touched project is not listed"
assert_no_line "$out" 'code/busy/node_modules' "project with a running process (cwd) is not listed"
assert_line    "$out" $'^build-output:~/code/old/.nuxt\tregenerable' "build output of a stale project"
assert_line    "$out" $'^project-dir:~/tests/plain\tdata\t.*git=no-git' "throwaway dir without git"
assert_line    "$out" $'^project-dir:~/tests/clean\tdata\t.*git=safe' "throwaway repo pushed and clean: safe"
assert_line    "$out" $'^project-dir:~/tests/local\tdata\t.*git=no-remote' "throwaway repo without remote"
assert_line    "$out" $'^project-dir:~/tests/dirty\tdata\t.*git=dirty:1' "throwaway repo with uncommitted work"
assert_line    "$out" $'^node-modules-all:~/tests/local\tregenerable' "unsafe throwaway offers node_modules only"
assert_no_line "$out" '^node-modules-all:~/tests/clean' "safe throwaway needs no node_modules-only option"
assert_no_line "$out" '^node-modules:~/tests/' "throwaway projects are not double-counted as node-modules"
assert_line    "$out" $'^pnpm-store:v11\tregenerable' "active pnpm generation"
assert_line    "$out" $'^pnpm-store-old:v10\tregenerable' "older generation without links/"
assert_line    "$out" $'^pnpm-store-kept:v9\tinfo' "older generation WITH links/ is kept"
assert_line    "$out" $'^pnpm-store-kept:v12\tinfo' "newer generation is kept"
assert_line    "$out" $'^playwright-browser:chromium-200\tregenerable' "unreferenced Playwright revision"
assert_no_line "$out" 'playwright-browser:chromium-100' "referenced Playwright revision is kept"
assert_line    "$out" $'^junk-file:~/java_error_in_idea.hprof\tregenerable' "heap dump in home"
assert_line    "$out" $'^junk-file:~/Downloads/win.iso\tregenerable' "installer image in Downloads"
assert_line    "$out" $'^jetbrains-old:~/Library/Application Support/JetBrains/WebStorm2025.3\tregenerable' "older JetBrains version"
assert_no_line "$out" '^jetbrains-old:.*WebStorm2026\.1'$'\t' "newest JetBrains version is kept"
assert_line    "$out" $'^docker-build-cache\tregenerable\t21180' "docker build cache reclaimable MB"
assert_line    "$out" $'^docker-images\tregenerable\t500\t1 images pulled from a public registry' "pulled images no container references: one regenerable block"
assert_line    "$out" $'^docker-image-local:sha256:ccc\tdata\t250\tlocal image from 2026-11-01, tagged demo-api:local' "an unused local build is its own data line"
assert_line    "$out" $'^docker-image-local:sha256:ddd\tdata\t100\t.*untagged: superseded' "an untagged local build is named superseded"
assert_no_line "$out" 'docker-image-local:sha256:(aaa|bbb)' "pulled or used images are no local-build lines"
assert_line    "$out" $'^docker-volume:crm_data\tdata\t2500' "named unused volume is data"
assert_no_line "$out" 'docker-volume:live_data' "volume in use is not listed"
assert_line    "$out" $'^docker-volumes-anonymous\tdata\t300\t1 anonymous' "anonymous unused volumes aggregated"
assert_line    "$out" $'^docker-container:old_db\tregenerable' "container stopped long ago"
assert_no_line "$out" 'docker-container:fresh_db' "container stopped today is kept"
[ "$(uname)" = Darwin ] && assert_line "$out" $'^guard:docker-image-guard\tinfo\t0\tmissing' "audit names the docker image guard where docker exists"
order="$(printf '%s\n' "$out" | grep -v '^#' | cut -f2 | uniq | tr '\n' ' ')"
[ "$order" = "regenerable data info " ] && ok "sorted regenerable → data → info" || fail "sorted by class" "got: $order"
out="$(DOCKER_DOWN=1 "${AUDIT[@]}")"
assert_line    "$out" $'^docker\tinfo\t0\tdaemon not running' "stopped Docker daemon is reported, not an error"

# ---------------------------------------------------------------- clean
echo "disk-clean.sh"
out="$("${CLEAN[@]}" node-modules:~/code/old)"
assert_line "$out" $'^refused\tnode-modules:~/code/old\t' "refuses a node-modules id that is not a node_modules dir"
mkdir -p "$HOME/elsewhere/node_modules"
out="$("${CLEAN[@]}" node-modules:~/elsewhere/node_modules)"
assert_line "$out" '^refused.*outside the code root' "refuses node_modules outside the code root"
out="$("${CLEAN[@]}" node-modules:~/code/busy/node_modules)"
assert_line "$out" '^refused.*running process' "refuses a project in use"
out="$("${CLEAN[@]}" --dry-run node-modules:~/code/old/node_modules)"
assert_line "$out" '^dry-run' "dry-run reports"; assert_exists "$HOME/code/old/node_modules" "dry-run deletes nothing"
echo "bash $SCRIPTS/disk-clean.sh node-modules:$HOME/code/old/node_modules" >> "$TMP/ps.txt"
out="$("${CLEAN[@]}" "node-modules:$HOME/code/old/node_modules")"
assert_line "$out" $'^ok\tnode-modules:' "absolute-path id is not blocked by the executor's own command line"
assert_missing "$HOME/code/old/node_modules" "stale node_modules removed"
assert_line "$out" '^# freed_mb=-?[0-9]+ free_mb=[0-9]+' "reports the df-measured gain"

out="$("${CLEAN[@]}" project-dir:~/tests/dirty)"
assert_line "$out" '^refused.*git=dirty:1' "refuses a project with uncommitted work"
assert_exists "$HOME/tests/dirty/work.txt" "unsaved work survives the refusal"
out="$("${CLEAN[@]}" project-dir:~/tests/local)"
assert_line "$out" '^refused.*git=no-remote' "refuses a repo whose commits exist only here"
out="$("${CLEAN[@]}" node-modules-all:~/tests/local)"
assert_line "$out" $'^ok\tnode-modules-all:~/tests/local\t1 node_modules' "node-modules-all frees space and keeps the repo"
assert_exists "$HOME/tests/local/.git" "repo kept"; assert_missing "$HOME/tests/local/node_modules" "its node_modules gone"
out="$("${CLEAN[@]}" --accept-data-loss project-dir:~/tests/dirty)"
assert_line "$out" '^ok.*git=dirty:1' "--accept-data-loss deletes after explicit confirmation"
out="$("${CLEAN[@]}" project-dir:~/tests/clean project-dir:~/tests/plain)"
assert_missing "$HOME/tests/clean" "safe repo deleted"; assert_missing "$HOME/tests/plain" "dir without git deleted"
out="$("${CLEAN[@]}" project-dir:~/code)"
assert_line "$out" '^refused.*top-level' "refuses a top-level directory"

out="$("${CLEAN[@]}" docker-volume:live_data docker-volume:crm_data)"
assert_line "$out" $'^refused\tdocker-volume:live_data\tin use' "refuses a volume a container uses"
grep -q 'docker volume rm crm_data' "$TMP/calls.txt" && ok "removes an unused volume" || fail "removes an unused volume"
out="$("${CLEAN[@]}" docker-container:running_db docker-container:old_db)"
assert_line "$out" $'^refused\tdocker-container:running_db\tstate is running' "refuses a running container"
grep -q 'docker rm old_db' "$TMP/calls.txt" && ok "removes a stopped container" || fail "removes a stopped container"
out="$("${CLEAN[@]}" docker-images)"
assert_line "$out" $'^ok\tdocker-images\t1 pulled images without a container; local builds and private images stay' "docker-images removes pulled images only"
grep -q '^docker image rm redis:7$' "$TMP/calls.txt" && ok "removes the pulled image by its tag, unforced" || fail "removes the pulled image by its tag"
grep -qE 'image prune|image rm .*demo-api' "$TMP/calls.txt" && fail "docker-images leaves local builds alone" || ok "docker-images leaves local builds alone"
out="$("${CLEAN[@]}" docker-image-local:sha256:aaa docker-image-local:sha256:ccc docker-image-local:sha256:ddd)"
assert_line "$out" $'^refused\tdocker-image-local:sha256:aaa\tnot an unused local or private image' "refuses a used or pulled image as local build"
assert_line "$out" $'^ok\tdocker-image-local:sha256:ccc\tdocker image rm demo-api:local' "removes a tagged local build by its tag"
assert_line "$out" $'^ok\tdocker-image-local:sha256:ddd\tdocker image rm demo-api@sha256:ddd' "removes an untagged local build by its digest name"
printf '/usr/local/bin/docker build -t x .\n' > "$TMP/ps.txt"
out="$("${CLEAN[@]}" docker-images)"
assert_line "$out" $'^refused\tdocker-images\tDocker is pulling, building' "no image removal while a build runs"
# BuildKit holds its lock for the whole prune: a build that starts meanwhile waits for it. Under
# a full swap a prune took 79 min and a parallel session's build timed out after 1 h (2026-11-25).
out="$("${CLEAN[@]}" docker-build-cache)"
assert_line "$out" $'^refused\tdocker-build-cache\tDocker is pulling, building' "no build-cache prune while a build runs"
grep -q 'builder prune' "$TMP/calls.txt" && fail "the refused prune never starts" || ok "the refused prune never starts"
: > "$TMP/ps.txt"
out="$("${CLEAN[@]}" docker-build-cache)"
assert_line "$out" $'^ok\tdocker-build-cache\tdocker builder prune -a' "prunes the build cache when nothing builds"
grep -q '^docker builder prune -a -f$' "$TMP/calls.txt" && ok "prune runs with -a -f" || fail "prune runs with -a -f"
: > "$TMP/calls.txt"; rm -f "$TMP/prune.pid"
# The build appears once the prune runs, not after a fixed delay: on a loaded machine the executor
# reached its pre-check late, saw the build there and never pruned (4 of 8 runs failed under full
# swap, 2026-11-25). The fake prune lasts 20 s, so a prune that is waited for cannot pass for a
# stopped one, and the check below looks at the prune process itself.
start=$SECONDS
( for _ in $(seq 300); do [ -s "$TMP/prune.pid" ] && break; sleep 0.1; done
  printf '/usr/local/bin/docker compose build api\n' > "$TMP/ps.txt" ) &
out="$(PRUNE_SLEEP=20 LT_DISK_POLL_SECONDS=0.2 "${CLEAN[@]}" docker-build-cache)"; wait
assert_line "$out" $'^refused\tdocker-build-cache\tstopped: a Docker build started' "a build starting mid-prune stops the prune"
[ $((SECONDS - start)) -lt 15 ] && ok "the prune is stopped, not waited for" || fail "the prune is stopped, not waited for" "took $((SECONDS - start)) s"
kill -0 "$(cat "$TMP/prune.pid")" 2>/dev/null && fail "the stopped prune does not run on" "prune still running" || ok "the stopped prune does not run on"
: > "$TMP/ps.txt"

out="$("${CLEAN[@]}" pnpm-store-old:v9 pnpm-store-old:v12 pnpm-store-old:v10)"
assert_line "$out" $'^refused\tpnpm-store-old:v9\t.*global virtual store' "keeps an older generation with links/"
assert_line "$out" $'^refused\tpnpm-store-old:v12\t.*not older' "keeps a newer generation"
assert_missing "$S/v10" "removes an older generation"
echo "node /x/pnpm/bin/pnpm.cjs install --frozen-lockfile" > "$TMP/ps.txt"
out="$("${CLEAN[@]}" pnpm-store:v11)"
assert_line "$out" '^refused.*writing to the store' "no prune while an install writes"
: > "$TMP/ps.txt"
out="$("${CLEAN[@]}" pnpm-store:v10 pnpm-store:v11)"
assert_line "$out" $'^refused\tpnpm-store:v10\t.*not the active' "prunes only the active generation"
grep -q '^pruned' "$TMP/calls.txt" && ok "prunes the active store" || fail "prunes the active store"

out="$("${CLEAN[@]}" playwright-browser:chromium-100 playwright-browser:chromium-200)"
assert_line "$out" $'^refused\tplaywright-browser:chromium-100\t.*used by' "keeps a referenced browser"
assert_missing "$PW/chromium-200" "removes an unreferenced browser"
out="$("${CLEAN[@]}" junk-file:~/notes.txt junk-file:~/java_error_in_idea.hprof)"
assert_line "$out" $'^refused\tjunk-file:~/notes.txt' "junk-file accepts only .hprof/.iso/.dmg"
assert_missing "$HOME/java_error_in_idea.hprof" "removes a heap dump"
out="$("${CLEAN[@]}" "jetbrains-old:~/Library/Application Support/JetBrains/WebStorm2026.1" "jetbrains-old:~/Library/Application Support/JetBrains/WebStorm2025.3")"
assert_line "$out" '^refused.*newest' "keeps the newest JetBrains version"
assert_missing "$JB/WebStorm2025.3" "removes the older JetBrains version"
out="$("${CLEAN[@]}" photos-library:~/Pictures/x.photoslibrary something-else:x)"
assert_line "$out" '^refused.*report only' "personal findings are never acted on"
assert_line "$out" $'^refused\tsomething-else:x\tunknown id' "unknown ids are refused"

# ---------------------------------------------------------------- real process table
# The stubs above cannot reproduce a self-match: the real ps lists the matcher process itself.
# A snapshot taken on the left of a pipe saw the awk/grep on the right, whose arguments carry
# the path — every path read as "in use" (2026-10-03). Checked against the REAL ps and lsof.
echo "process matching against the real ps"
out="$(PATH=/usr/bin:/bin:/usr/sbin:/sbin bash -c '. "$1/lib/disk-common.sh"
  path_in_use "/nonexistent/disk-test-$$/project" && echo path:HIT || echo path:MISS
  proc_mentions "/nonexistent-marker-$$/" && echo mention:HIT || echo mention:MISS' _ "$SCRIPTS")"
assert_line "$out" '^path:MISS$' "path_in_use does not match its own matcher process"
assert_line "$out" '^mention:MISS$' "proc_mentions does not match its own matcher process"

# ---------------------------------------------------------------- linked worktrees, volume age
echo "linked worktrees and volume age"
W="$HOME/code/wtmain"; mkproject "$W" old; git init -q "$W"; echo node_modules > "$W/.gitignore"; gitc "$W" add -A; gitc "$W" commit -m init
gitc "$W" worktree add "$W/.claude/worktrees/agent-1" -b agent-1
WT="$W/.claude/worktrees/agent-1"; mkdir -p "$WT/node_modules/pkg"; echo x > "$WT/node_modules/pkg/i.js"
D20="$(date -v-20d +%Y%m%d%H%M 2>/dev/null || date -d '20 days ago' +%Y%m%d%H%M)"
touch -t "$D20" "$WT/package.json" "$WT/pnpm-lock.yaml" "$W/.git/worktrees/agent-1/index" "$W/.git/index"
out="$("${AUDIT[@]}")"
assert_line    "$out" $'^node-modules:~/code/wtmain/.claude/worktrees/agent-1/node_modules\tregenerable' "a linked worktree is stale after 14 days"
assert_no_line "$out" $'^node-modules:~/code/wtmain/node_modules\t' "its main checkout still has 90 days"
rm -rf "$W"

# ---------------------------------------------------------------- tracked files, unattended runs
echo "tracked files and --unattended"
T="$HOME/code/tracked"; mkproject "$T" old; mkdir -p "$T/dist" "$T/.nuxt"; echo built > "$T/dist/a.js"; echo x > "$T/.nuxt/x"
git init -q "$T"; printf 'node_modules\n.nuxt\n' > "$T/.gitignore"; gitc "$T" add -A; gitc "$T" commit -m init; touch -t $OLD "$T/.git/index"
out="$("${AUDIT[@]}")"
assert_no_line "$out" $'^build-output:~/code/tracked/dist\t' "a committed dist is no finding"
assert_line    "$out" $'^build-output:~/code/tracked/.nuxt\tregenerable' "an ignored build output still is"
assert_line "$("${CLEAN[@]}" 'build-output:~/code/tracked/dist')" $'^refused\t.*git tracks files' "a committed dist is refused even when picked"
assert_exists "$T/dist/a.js" "the committed dist survives"
mv "$T/.git" "$T/.git-away"; echo "gitdir: $TMP/gone" > "$T/.git"
assert_line "$("${CLEAN[@]}" 'build-output:~/code/tracked/dist')" $'^refused\t' "an unreadable repository is refused"
rm "$T/.git"; mv "$T/.git-away" "$T/.git"
V="$HOME/code/vendored"; mkproject "$V" old; git init -q "$V"; gitc "$V" add -A; gitc "$V" commit -m init; touch -t $OLD "$V/.git/index"
echo uncommitted > "$V/node_modules/pkg/index.js"
assert_no_line "$("${AUDIT[@]}")" $'^node-modules:~/code/vendored/' "a committed node_modules is no finding"
assert_line "$("${CLEAN[@]}" 'node-modules:~/code/vendored/node_modules')" $'^refused\t.*git tracks files' "a committed node_modules is refused"
"${CLEAN[@]}" 'node-modules-all:~/code/vendored' >/dev/null
assert_exists "$V/node_modules/pkg/index.js" "node-modules-all skips a committed node_modules"
rm -rf "$V"

for id in "docker-volumes-anonymous" "docker-volume:$anon" "docker-container:old_db" "docker-image-local:sha256:ccc" \
  "build-output:~/code/tracked/.nuxt" "xcode-simulators-unavailable" "xcode-device-support" "project-dir:~/tests/clean" \
  "node-modules-all:~/tests/clean" "junk-file:~/Downloads/win.iso" "mongo-log" "some-later-kind"; do
  assert_line "$("${CLEAN[@]}" --unattended --dry-run "$id")" $'^refused\t.*only after the user picked it' "unattended: ${id%%:*} is refused"
done
NM="$T/node_modules"; U=("${CLEAN[@]}" --unattended 'node-modules:~/code/tracked/node_modules')
at() { date -v"$1" +%Y%m%d%H%M.%S 2>/dev/null || date -d "$2" +%Y%m%d%H%M.%S; }
IN5="$(at +5M '5 minutes')"; IN9="$(at +9M '9 minutes')"; AGO5="$(at -5M '5 minutes ago')"
assert_line "$("${U[@]}")" 'may not restore it' "unattended: node_modules without an install marker stays"
touch -t $OLD "$NM/pkg/index.js"; echo '{}' > "$NM/pkg/package.json"; echo x > "$NM/.package-lock.json"; touch -t "$AGO5" "$NM/.package-lock.json"
assert_line "$("${U[@]}")" 'may not restore it' "unattended: a copied or restored tree stays"
echo x > "$NM/.package-lock.json"; touch -t "$IN5" "$NM/pkg/index.js"
assert_line "$("${U[@]}")" 'files edited after the install' "unattended: a hand-edited package stays"
# Real installs renew the marker and leave the edit: it must still count (review of 8.51.0).
touch -t "$IN9" "$NM/.package-lock.json"
assert_line "$("${U[@]}")" 'files edited after the install' "unattended: a later install does not hide the edit"
touch -t $OLD "$NM/pkg/index.js"; touch -t "$IN5" "$NM/pkg/package.json"
assert_line "$("${U[@]}")" 'files edited after the install' "unattended: an edited package.json counts too"
touch -t $OLD "$NM/pkg/package.json" "$NM/pkg"
assert_line "$("${U[@]}")" 'files edited after the install' "unattended: a tree copied with its timestamps stays after the next install"
touch "$NM/pkg"
assert_exists "$NM/pkg/index.js" "the hand edits survive"
rm "$NM/.package-lock.json"; mkdir -p "$NM/.cache" "$NM/.pnpm/a@1/node_modules/@s/a" "$NM/.bin"
echo x > "$NM/.modules.yaml"; touch -t "$IN9" "$NM/.modules.yaml"; touch -t $OLD "$NM/pkg/"*
assert_line "$("${U[@]}")" 'may not restore it' "unattended: a folder pnpm did not link in stays"
rm -r "$NM/pkg"; A="$NM/.pnpm/a@1/node_modules/@s/a"; echo '{}' > "$A/package.json"; echo patched > "$A/index.js"; touch -t "$IN5" "$A/index.js"
assert_line "$("${U[@]}")" 'files edited after the install' "unattended: a hand edit in the virtual store counts"
touch -t $OLD "$A/index.js"
touch "$T/package.json"
assert_line "$("${U[@]}")" 'worked on the project recently' "unattended: a project resumed since the audit stays"
touch -t $OLD "$T/package.json"
for f in "$NM/.cache/c" "$NM/.bin/tool" "$NM/.pnpm/lock.yaml"; do echo x > "$f"; touch -t "$IN5" "$f"; done
mv "$T/pnpm-lock.yaml" "$TMP/lock"
assert_line "$("${U[@]}")" 'may not restore it' "unattended: an untouched install without a lockfile stays"
mv "$TMP/lock" "$T/pnpm-lock.yaml"
assert_line "$("${U[@]}")" $'^ok\t' "unattended: an untouched install goes, caches and .bin do not count"
assert_missing "$NM" "the untouched install is removed"
rm -rf "$T"; : > "$TMP/calls.txt"

# ---------------------------------------------------------------- docker image guard
# Run from a copy laid out like the installed one, so it is tested on Linux CI too. The rule it
# encodes: remove only images pulled from a registry that no container uses, never a local build.
# Under the containerd store a local build carries a RepoDigest as well (2026-11-07), which is why
# the origin comes from Identity and RepoDigests counts only on the classic store.
echo "docker-image-guard.sh"
GD="$TMP/guard-run"; mkdir -p "$GD/lib"
cp "$SCRIPTS/guards/docker-image-guard.sh" "$GD/"; cp "$SCRIPTS/lib/disk-common.sh" "$GD/lib/"
GUARD=(env LT_DISK_GUARD_PATH="$STUB:/usr/bin:/bin" bash "$GD/docker-image-guard.sh")
STAMP_D="$HOME/.local/state/lt-dev/docker-image-guard.last-run"
pull() { printf '{"Pull":[{"Repository":"docker.io/library/%s"}]}' "$1"; }
images_fixture() {
  printf 'c1\tsha256:used\n' > "$D/containers.txt"
  : > "$D/removed.txt"; : > "$D/refuse.txt"; : > "$D/testcontainers.txt"
  {
    printf 'sha256:pulled\t%s\t1\t104857600\t2\t2026-11-01T00:00:00Z\tredis:7 redis:latest\tredis@sha256:pulled\n' "$(pull redis)"
    printf 'sha256:used\t%s\t1\t52428800\t1\t2026-11-01T00:00:00Z\tpostgres:18\tpostgres@sha256:used\n' "$(pull postgres)"
    printf 'sha256:built\t{"Build":[{"Ref":"x1"}]}\t1\t73400320\t1\t2026-11-01T00:00:00Z\tdemo-api:local\tdemo-api@sha256:built\n'
    printf 'sha256:both\t{"Build":[{"Ref":"x2"}],"Pull":[{"Repository":"docker.io/library/node"}]}\t1\t1048576\t1\t2026-11-01T00:00:00Z\tdemo-node:1\tdemo-node@sha256:both\n'
    printf 'sha256:loaded\tnull\t1\t1048576\t1\t2026-11-01T00:00:00Z\tloaded:1\tloaded@sha256:loaded\n'
    printf 'sha256:untagged\t%s\t1\t2097152\t0\t2026-11-01T00:00:00Z\t\tgateway@sha256:untagged\n' "$(pull gateway)"
    printf 'sha256:raced\t%s\t1\t1048576\t1\t2026-11-01T00:00:00Z\tmailpit:1\tmailpit@sha256:raced\n' "$(pull mailpit)"
    printf 'sha256:local\tnull\t0\t1048576\t1\t2026-11-01T00:00:00Z\tprobe:1\t\n'
  } > "$D/image.txt"
  cut -f1,4 "$D/image.txt" > "$D/images.txt"
  rm -f "$STAMP_D"; : > "$TMP/calls.txt"; : > "$TMP/ps.txt"
}

images_fixture
echo '[["driver-type","io.containerd.snapshotter.v1"]]' > "$D/driver.txt"
out="$(. "$SCRIPTS/lib/disk-common.sh"; docker_pulled_unused | cut -f1 | tr '\n' ' ')"
[ "$out" = "sha256:pulled sha256:raced sha256:untagged " ] && ok "containerd store: only pulled, unused images are candidates" || fail "containerd store candidates" "got: $out"
echo 'sha256:raced' > "$D/refuse.txt"
mkdir -p "$HOME/.config/lt-dev"; printf '# offline rollback\nredis:7  # keep\n' > "$HOME/.config/lt-dev/docker-image-keep"
out="$("${GUARD[@]}" --dry-run)"
assert_no_line "$out" 'would remove redis:7' "an image on the keep list stays"
rm "$HOME/.config/lt-dev/docker-image-keep"
out="$("${GUARD[@]}" --dry-run)"
assert_line    "$out" 'would remove redis:7 redis:latest \(100 MB\)' "dry-run names every tag of a pulled image"
assert_no_line "$out" 'demo-api|demo-node|loaded|postgres|probe' "dry-run never lists a build, an unknown origin or a used image"
grep -q 'image rm' "$TMP/calls.txt" && fail "dry-run removes nothing" || ok "dry-run removes nothing"
assert_missing "$STAMP_D" "dry-run leaves no stamp"
out="$("${GUARD[@]}")"; debug guard "$out"
grep -q '^docker image rm redis:7 redis:latest$' "$TMP/calls.txt" && ok "removes a pulled image by all its tags" || fail "removes a pulled image by all its tags"
grep -q '^docker image rm gateway@sha256:untagged$' "$TMP/calls.txt" && ok "removes an untagged pulled image by its digest name" || fail "untagged image by digest"
grep -q -- '--force\|-f ' "$TMP/calls.txt" && fail "never forces a removal" || ok "never forces a removal"
assert_line "$out" 'kept mailpit:1: .*conflict' "an image a container started using is refused, not forced"
assert_line "$out" 'done: removed 2 images, 102 MB by image size.*1 kept' "summary counts removed and kept images"
assert_exists "$STAMP_D" "a completed run leaves its stamp"
out="$("${GUARD[@]}")"
assert_line "$out" 'last run 0 d ago \(< 7 d\) — skipped' "acts at most once a week"

images_fixture
echo '[["Root Dir","/var/lib/docker/overlay2"]]' > "$D/driver.txt"
# On the classic store a build gets no RepoDigest.
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "sha256:built" || $1 == "sha256:both" { $3 = 0 } { print }' "$D/image.txt" > "$D/image.tmp" && mv "$D/image.tmp" "$D/image.txt"
out="$(IDENTITY_UNSUPPORTED=1 bash -c '. "$1/lib/disk-common.sh"; docker_pulled_unused' _ "$SCRIPTS" | cut -f1 | tr '\n' ' ')"
[ "$out" = "sha256:loaded sha256:pulled sha256:raced sha256:untagged " ] && ok "classic store without Identity: RepoDigests decides, a build without digest stays" || fail "classic store candidates" "got: $out"
out="$(. "$SCRIPTS/lib/disk-common.sh"; docker_pulled_unused | cut -f1 | tr '\n' ' ')"
case "$out" in *built*|*both*) fail "classic store: a recorded build is kept" "got: $out" ;; *) ok "classic store: a recorded build is kept" ;; esac

images_fixture
echo '[["driver-type","io.containerd.snapshotter.v1"]]' > "$D/driver.txt"
out="$(DOCKER_DOWN=1 "${GUARD[@]}")"
assert_line "$out" 'Docker is not running — skipped' "skips while Docker is not running"
assert_missing "$STAMP_D" "a skipped run is retried, no stamp"
busy_case() {  # busy_case <ps line> <expect hit|miss> <name>
  printf '%s\n' "$1" > "$TMP/ps.txt"
  local got; got="$(. "$SCRIPTS/lib/disk-common.sh"; docker_busy)"
  if [ "$2" = hit ]; then [ -n "$got" ] && ok "$3" || fail "$3" "not detected: $1"
  else [ -z "$got" ] && ok "$3" || fail "$3" "false positive: $got"; fi
}
busy_case '/usr/local/bin/docker pull redis:7' hit "busy: docker pull"
busy_case '/usr/local/bin/docker --context desktop-linux build -t probe:1 .' hit "busy: docker build after a global flag with a value"
busy_case '/home/dev/.docker/cli-plugins/docker-compose compose -f a.yml -p demo up -d' hit "busy: compose plugin running up"
busy_case '/usr/local/bin/docker buildx bake' hit "busy: buildx bake"
busy_case 'docker run --rm grafana/k6 run -' hit "busy: docker run"
busy_case '/opt/homebrew/bin/gitlab-runner exec docker test' hit "busy: gitlab-runner exec"
busy_case '/opt/homebrew/bin/act -j build' hit "busy: act"
busy_case '/usr/local/bin/docker compose -f a.yml exec app pnpm run build' miss "not busy: compose exec running a build inside a container"
busy_case '/usr/local/bin/docker compose logs -f' miss "not busy: following logs"
busy_case 'bash -c echo docker pull later' miss "not busy: docker named only as an argument"
printf '/usr/local/bin/docker pull redis:7\n' > "$TMP/ps.txt"
out="$("${GUARD[@]}")"
assert_line "$out" 'skipped, Docker is pulling, building or creating' "guard skips during a pull"
: > "$TMP/ps.txt"; echo 9a1 > "$D/testcontainers.txt"
out="$("${GUARD[@]}")"
assert_line "$out" 'Testcontainers session \(1 containers\)' "guard skips during a Testcontainers session"
grep -q 'image rm' "$TMP/calls.txt" && fail "a skipped run removes nothing" || ok "a skipped run removes nothing"
: > "$D/testcontainers.txt"
out="$("${GUARD[@]}" --force)"
assert_line "$out" 'done: removed 3 images' "--force runs regardless of the stamp"

# Only what a public registry still serves by its exact digest goes. A company registry expires tags by
# its own rules, and until 2026-12-25 every pulled image counted as restorable, whatever its registry.
images_fixture
printf 'sha256:priv\t%s\t1\t1048576\t1\t2026-11-01T00:00:00Z\tregistry.example.com:5050/team/app:1\tregistry.example.com:5050/team/app@sha256:priv\n' "$(pull app)" >> "$D/image.txt"
printf 'sha256:retag\t%s\t1\t1048576\t1\t2026-11-01T00:00:00Z\tteam-app:1\tregistry.example.com:5050/team/app@sha256:retag\n' "$(pull app)" >> "$D/image.txt"   # renamed locally
printf 'sha256:privold\t%s\t1\t1048576\t0\t2026-11-01T00:00:00Z\t\tregistry.example.com:5050/team/app@sha256:privold\n' "$(pull app)" >> "$D/image.txt"
cut -f1,4 "$D/image.txt" > "$D/images.txt"
echo 'redis@sha256:pulled' > "$D/gone.txt"
out="$("${GUARD[@]}")"; debug guard "$out"
assert_line "$out" 'kept redis:7 redis:latest: the registry did not confirm' "an image its registry no longer serves is kept"
grep -qE 'image rm .*(redis|registry.example.com|team-app)' "$TMP/calls.txt" && fail "neither an expired nor a private image is removed" || ok "neither an expired nor a private image is removed"
grep -q '^hub HEAD mailpit@sha256:raced$' "$TMP/calls.txt" && ok "Docker Hub is asked for the digest with HEAD" || fail "Docker Hub is asked for the digest with HEAD"
grep -q 'manifest inspect' "$TMP/calls.txt" && fail "a Docker Hub proof spends no pull quota" || ok "a Docker Hub proof spends no pull quota"
serves() { (. "$SCRIPTS/lib/disk-common.sh"; registry_serves "$1"); }
echo 'quay.io/a/b@sha256:old' >> "$D/gone.txt"
serves quay.io/a/b@sha256:new && ok "another registry confirms through docker manifest inspect" || fail "another registry confirms"
serves quay.io/a/b@sha256:old && fail "another registry without the digest" || ok "another registry without the digest"
serves docker.io/library/redis@sha256:pulled && fail "docker.io prefix reaches the Hub" || ok "docker.io prefix reaches the Hub"
t0=$SECONDS
REGISTRY_HANGS=1 LT_DISK_REGISTRY_SECONDS=1 serves quay.io/a/b@sha256:new && fail "a silent registry is no proof" || ok "a silent registry is no proof"
[ $((SECONDS - t0)) -lt 15 ] && ok "a silent registry is cut off" || fail "a silent registry is cut off" "$((SECONDS - t0)) s"
serves redis:7 && fail "a tag is no proof" || ok "a tag is no proof"
assert_line "$out" 'done: removed 2 images' "confirmed public images still go"
images_fixture; cut -f8 "$D/image.txt" > "$D/gone.txt"
out="$("${GUARD[@]}")"
assert_line "$out" 'no image confirmed' "offline: nothing is removed"
grep -q 'image rm' "$TMP/calls.txt" && fail "offline: no removal call" || ok "offline: no removal call"
assert_missing "$STAMP_D" "offline: retried on the next run, no stamp"
: > "$D/gone.txt"
out="$(PULL_AFTER_PROOF=1 "${GUARD[@]}")"
assert_line "$out" 'skipped, Docker is pulling' "a pull started during the lookups stops the guard"
images_fixture
out="$(PULL_AFTER_PROOF=1 "${CLEAN[@]}" docker-images)"
assert_line "$out" $'^refused\tdocker-images\tDocker is pulling' "a pull started during the lookups stops disk-clean"
# A build that finishes during the lookups takes the tag over; the removal by name must not hit it.
for how in guard clean; do
  images_fixture; echo ' redis:latest ' > "$D/moved.txt"
  if [ "$how" = guard ]; then out="$("${GUARD[@]}")"; assert_line "$out" 'kept redis:7 redis:latest: a name points to another image' "$how: says why a moved tag stays"
  else out="$("${CLEAN[@]}" --unattended docker-images)"; assert_line "$out" '1 kept because a container or another image' "$how: says why a moved tag stays"; fi
  grep -q 'image rm redis' "$TMP/calls.txt" && fail "$how: a tag that moved to a fresh build is not removed" || ok "$how: a tag that moved to a fresh build is not removed"
done
rm "$D/moved.txt"
images_fixture; echo 'redis@sha256:pulled' > "$D/gone.txt"
printf 'sha256:priv\t%s\t1\t1048576\t1\t2026-11-01T00:00:00Z\tregistry.example.com:5050/team/app:1\tregistry.example.com:5050/team/app@sha256:priv\n' "$(pull app)" >> "$D/image.txt"
printf 'sha256:retag\t%s\t1\t1048576\t1\t2026-11-01T00:00:00Z\tteam-app:1\tregistry.example.com:5050/team/app@sha256:retag\n' "$(pull app)" >> "$D/image.txt"   # renamed locally
printf 'sha256:privold\t%s\t1\t1048576\t0\t2026-11-01T00:00:00Z\t\tregistry.example.com:5050/team/app@sha256:privold\n' "$(pull app)" >> "$D/image.txt"
cut -f1,4 "$D/image.txt" > "$D/images.txt"
out="$("${CLEAN[@]}" --unattended docker-images)"
assert_line "$out" '2 pulled images without a container, 1 kept because the registry did not confirm' "disk-clean --unattended keeps what is not confirmed"
grep -qE 'image rm .*(redis|registry.example.com|team-app)' "$TMP/calls.txt" && fail "disk-clean --unattended leaves private images" || ok "disk-clean --unattended leaves private images"
out="$("${CLEAN[@]}" docker-image-local:sha256:priv)"
assert_line "$out" $'^ok\tdocker-image-local:sha256:priv\t' "a private image goes when the user picks it"
: > "$D/gone.txt"
for r in redis:7 library/redis grafana/grafana@sha256:a docker.io/x/y ghcr.io/a/b quay.io/a/b mcr.microsoft.com/a; do
  (. "$SCRIPTS/lib/disk-common.sh"; docker_public_ref "$r") && ok "public: $r" || fail "public: $r"; done
for r in registry.example.com/a/b:1 localhost/a localhost:5000/a git.example.com:5050/a/b ghcr.io.example.com/a; do
  (. "$SCRIPTS/lib/disk-common.sh"; docker_public_ref "$r") && fail "private: $r" || ok "private: $r"; done

# ---------------------------------------------------------------- learning
# Run from the plugin folder, so Linux CI covers it too. The rule under test: history changes order,
# timing and effort, never what may be deleted.
echo "disk-cleanup-guard.sh learns"
# Free space comes from a stub: on a busy machine the real value moves by hundreds of MB during a test.
echo 0 > "$TMP/df.drop"; echo 0 > "$TMP/df.n"
cat > "$STUB/df" <<E
#!/bin/bash
n=\$(cat "$TMP/df.n"); echo \$((n + 1)) > "$TMP/df.n"
printf 'Filesystem 1024-blocks Used Available Capacity Mounted\\n/dev/x 1 1 %s 1%% /\\n' "\$((900000000 - n * \$(cat "$TMP/df.drop")))"
E
chmod +x "$STUB/df"
L="$TMP/learn"; NOW0=$(date +%s); H=3600
guard() { env LT_DISK_LEARN_DIR="$L" LT_DISK_GUARD_PATH="$STUB:/usr/bin:/bin" LT_DISK_LOAD="${LOAD:-1}" LT_DISK_IDLE="${IDLE-0}" LT_DISK_GUARD_LOW_GB="${LOW:-0}" "$@" bash "$SCRIPTS/guards/disk-cleanup-guard.sh" ${MODE:-}; }
learn() { LT_DISK_LEARN_DIR="$L" LT_DISK_NOW="$NOW0" bash -c '. "$1/lib/disk-common.sh"; . "$1/lib/disk-learn.sh"; shift; "$@"' _ "$SCRIPTS" "$@"; }
row() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$((NOW0 - $1 * H))" "$2" "$3" "$([ "${5:-ok}" = busy ] && echo 0 || echo 1)" 0 "$4" "${5:-ok}" >> "$L/runs.tsv"; }
reset() { rm -rf "$L"; mkdir -p "$L"; : > "$TMP/calls.txt"; : > "$TMP/ps.txt"; }
is() { [ "$1" = "$2" ] && ok "$3" || fail "$3" "got '$1', expected '$2'"; }

reset
is "$(learn learn_interval x 24 336)" 24 "without history the base interval applies"
row 300 x 10 0; is "$(learn learn_interval x 24 336)" 24 "one empty run changes nothing"
row 200 x 10 0; is "$(learn learn_interval x 24 336)" 48 "a second one doubles the pause"
for i in 1 2 3 4 5 6 7 8; do row $((100 - i)) x 10 0; done
is "$(learn learn_interval x 24 336)" 336 "the pause never exceeds its cap"
row 50 x 10 5000; is "$(learn learn_interval x 24 336)" 24 "a good run brings the base interval back"
learn learn_due x 24 336 && ok "due after the pause" || fail "due after the pause"
row 1 x 10 5000; learn learn_due x 24 336 && fail "not due right after a run" || ok "not due right after a run"

reset; row 30 b 10 5000; row 2 b 10 0 busy
learn learn_due b 24 336 && ok "a busy attempt does not start the pause" || fail "a busy attempt does not start the pause"
for i in 1 2 3 4 5; do row 1 b 10 0 busy; done
learn learn_due b 24 336 && fail "at most six busy attempts a day" || ok "at most six busy attempts a day"
reset; for i in 1 2 3 4 5 6 7; do printf '%s\tb\t10\t5\t0\t0\ttimeout\n' "$((NOW0 - i * H))" >> "$L/runs.tsv"; done
learn learn_due b 24 336 && ok "attempts that removed something are not capped" || fail "attempts that removed something are not capped"
reset; row 60 u 10 0 unclear; row 30 u 10 0 unclear
is "$(learn learn_interval u 24 336)" 24 "an unclear gain does not lengthen the pause"
row 1 u 10 0 unclear; learn learn_due u 24 336 && fail "but the step has run" || ok "but the step has run"

reset; for g in 100 100 90000 100 100; do row 40 m 60 $g; done
is "$(learn learn_rate m)" 100 "one outlier does not move the rate"
is "$(learn learn_rate new)" 999999999 "a step never measured goes first"

reset; is "$(learn learn_growth 100000)" 0 "no forecast without history"
printf '%s\t%s\n' "$((NOW0 - 12 * H))" 150000 > "$L/ticks.tsv"
is "$(learn learn_growth 100000)" 100000 "growth is scaled to a day"
is "$(learn learn_growth 200000)" 0 "a disk that empties has no growth"

reset; learn learn_refused 'node-modules:~/code/a b/node_modules'
is "$(printf 'node-modules:~/code/a b/node_modules\nother\n' | learn learn_skip_refused)" other "a refused folder pauses"
printf '%s\t1\tz\n' "$((NOW0 - 49 * H))" > "$L/refusals.tsv"
is "$(echo z | learn learn_skip_refused)" z "and is looked at again after two days"
printf '%s\t9\tz\n' "$((NOW0 - 337 * H))" > "$L/refusals.tsv"
is "$(echo z | learn learn_skip_refused)" z "at the latest after 14 days"

# The boundary: history that names other kinds, is broken or lies about gains deletes nothing extra.
reset
{ printf '%s\tdocker-volumes-anonymous\t1\t9\t0\t99999\tok\n' "$((NOW0 - 400 * H))"
  printf '%s\tproject-dir:~/code/old\t1\t9\t0\t99999\tok\n' "$((NOW0 - 400 * H))"
  printf 'garbage\n\t\t\t\n%s\tnpm-cache\t1\t1\t0\t-5\tok\n99999999999\tnpm-cache\t1\t1\t0\t5\tok\n$(touch %s/pwned)\tnpm-cache\t`touch %s/pwned`\t1\t0\t5\tok\n' "$NOW0" "$TMP" "$TMP"; } > "$L/runs.tsv"
printf 'x\ty\n$(touch %s/pwned)\t1\n' "$TMP" > "$L/ticks.tsv"; printf 'a\tb\tc\n' > "$L/refusals.tsv"
mkdir -p "$HOME/.npm"
out="$(LOW=999999 guard)"; debug tampered "$out"
grep -qE 'volume rm|docker rm |simctl' "$TMP/calls.txt" && fail "history never adds a kind to delete" || ok "history never adds a kind to delete"
assert_missing "$TMP/pwned" "history is never executed"
assert_exists "$HOME/code/old/package.json" "a project named in the history stays"
grep -q 'npm cache clean' "$TMP/calls.txt" && ok "broken lines are ignored, the defaults apply" || fail "broken lines are ignored, the defaults apply" "$out"
is "$(awk -F'\t' 'NF == 7 && $2 == "npm-cache" && $7 == "ok" && $1 + 0 >= '"$NOW0"' && $1 + 0 < 99999999999 && $6 >= 0' "$L/runs.tsv" | wc -l | tr -d ' ')" 1 "the run is recorded"
awk -F'\t' 'NF == 7 && $1 > '"$((NOW0 - H))"' && $1 < 99999999999' "$L/runs.tsv" | grep -q '/' && fail "run records hold no paths" || ok "run records hold no paths"

# Order: the step with the most space per minute goes first.
reset; row 400 npm-cache 600 100; row 400 docker-build-cache 60 9000
for s in node-modules playwright-browser yarn-cache bun-cache docker-images xcode-derived-data; do row 1 $s 1 900; done
guard LT_DISK_GUARD_LOW_GB=999999 >/dev/null
is "$(grep -nE 'npm cache clean|builder prune' "$TMP/calls.txt" | head -1 | grep -c builder)" 1 "the more productive step runs first"

# A pause learned in quiet times ends when space runs out, for the steps that always run too.
quiet() { reset; for i in 6 5 4 3 2; do row $((i * 24)) node-modules 10 0; done; }
quiet; LOW=1 guard >/dev/null; is "$(awk -F'\t' '$2 == "node-modules"' "$L/runs.tsv" | wc -l | tr -d ' ')" 5 "a learned pause holds while there is space"
quiet; LOW=999999 guard >/dev/null; is "$(awk -F'\t' '$2 == "node-modules"' "$L/runs.tsv" | wc -l | tr -d ' ')" 6 "it does not hold node_modules back when space runs out"

# A machine under load is left alone, but not for ever.
reset; out="$(LOAD=99999 LOW=0 guard)"
assert_line "$out" 'overloaded' "an overloaded machine is left alone"
assert_missing "$L/runs.tsv" "and nothing is recorded as a run"
reset; out="$(LOAD=99999 IDLE=56 LOW=0 guard)"
assert_no_line "$out" 'overloaded' "a high load with an idle CPU does not hold it back"
for t in '3.10 wait' '61.25 run'; do
  stub top "printf 'CPU usage: 1.0%% user, 1.0%% sys, 98.0%% idle \\nCPU usage: 9.0%% user, 9.0%% sys, ${t%% *}%% idle \\n'"
  reset; out="$(LOAD=99999 IDLE= LOW=0 guard env -u LT_DISK_IDLE)"
  case "$t" in
    *wait*) assert_line "$out" 'overloaded' "the second sample of top decides: busy" ;;
    *) assert_no_line "$out" 'overloaded' "the second sample of top decides: idle" ;;
  esac
done
rm -f "$STUB/top"
row 60 npm-cache 1 900; out="$(LOAD=99999 LOW=0 guard)"
assert_no_line "$out" 'overloaded' "after two days without a run it cleans all the same"
reset; out="$(LOAD=99999 LOW=999999 guard)"
assert_no_line "$out" 'overloaded' "as it does when space is nearly gone"

# Fast growth starts the low-space steps early: free now is above the limit, tomorrow it would not be.
reset; F="$("$STUB/df" -Pk "$HOME" | awk 'NR==2 {print int($4 / 1024)}')"
out="$(LOW=0 guard)"; grep -q 'npm cache clean' "$TMP/calls.txt" && fail "plenty of space, no low-space step" || ok "plenty of space, no low-space step"
if [ "$F" -gt 4096 ]; then
  reset; printf '%s\t%s\n' "$((NOW0 - 12 * H))" "$((F * 3))" > "$L/ticks.tsv"
  out="$(LOW=1 guard)"
  assert_line "$out" 'cleaning before space is low' "fast growth is announced"
  grep -q 'npm cache clean' "$TMP/calls.txt" && ok "fast growth starts the cleanup early" || fail "fast growth starts the cleanup early"
fi

# The user may let the low-space steps start earlier than "low"; the alarm and the emergency pace stay at "low".
START="$HOME/.config/lt-dev/disk-guard-start-gb"; mkdir -p "${START%/*}"
start_case() { reset; printf '%s\n' "$1" > "$START"; LOW=1 guard >/dev/null; grep -c 'npm cache clean' "$TMP/calls.txt"; }
is "$(start_case 999999)" 1 "a higher start value starts the low-space steps early"
assert_missing "$L/notified" "without the disk-full notification"
is "$(start_case 0)" 0 "a value below the limit changes nothing"
is "$(start_case 'x$(touch pwned)')" 0 "nor does one that is no number"
rm "$START"

# A Docker that does not answer costs seconds, not the run.
reset; cp "$STUB/docker" "$TMP/docker.off"; stub docker "[ \"\$1\" = info ] && { trap '' ALRM; exec sleep 60; }; exit 1"
sed 's/run_killed 20 docker info/run_killed 1 docker info/' "$SCRIPTS/guards/disk-cleanup-guard.sh" > "$TMP/guard-fast.sh"
mkdir -p "$TMP/hang/lib"; cp "$SCRIPTS"/lib/disk-*.sh "$SCRIPTS/lib/ensure-node-path.sh" "$TMP/hang/lib/"; cp "$SCRIPTS"/disk-audit.sh "$SCRIPTS"/disk-clean.sh "$TMP/hang/"; cp "$TMP/guard-fast.sh" "$TMP/hang/guard.sh"
t0=$(date +%s); LT_DISK_LEARN_DIR="$L" LT_DISK_LOAD=1 LT_DISK_GUARD_LOW_GB=999999 LT_DISK_GUARD_PATH="$STUB:/usr/bin:/bin" bash "$TMP/hang/guard.sh" >/dev/null 2>&1
[ $(( $(date +%s) - t0 )) -lt 50 ] && ok "a hanging Docker does not hold the run" || fail "a hanging Docker does not hold the run"
is "$(awk -F'\t' '$2 ~ /^docker-/ && $7 == "timeout"' "$L/runs.tsv" | wc -l | tr -d ' ')" 2 "both Docker steps are recorded for a retry"
# The time budget belongs to the deleting; a slow search must not use it up.
cat > "$TMP/hang/disk-audit.sh" <<'E'
case "$*" in *projects*) sleep "${SEARCH:-0}"; for n in 1 2 3 4 5 6 7; do printf 'node-modules:~/p%s\tregenerable\t0\tx\n' "$n"; done ;; esac
E
printf 'shift; for id in "$@"; do printf "ok\\t%%s\\tx\\n" "$id"; done\n' > "$TMP/hang/disk-clean.sh"
budget() { reset; env LT_DISK_LEARN_DIR="$L" LT_DISK_GUARD_LOW_GB=0 LT_DISK_GUARD_BUDGET="$1" SEARCH="$2" LT_DISK_GUARD_PATH="$STUB:/usr/bin:/bin" bash "$TMP/hang/guard.sh" >/dev/null 2>&1; awk -F'\t' '$2 == "node-modules" { print $4, $7 }' "$L/runs.tsv"; }
is "$(budget 0 0)" "5 timeout" "a used-up budget leaves the rest for the next start"
is "$(cat "$L/left-node-modules" | tr '\n' ' ')" "node-modules:~/p6 node-modules:~/p7 " "and remembers it"
again() { env LT_DISK_LEARN_DIR="$L" LT_DISK_GUARD_LOW_GB=0 LT_DISK_GUARD_PATH="$STUB:/usr/bin:/bin" bash "$TMP/hang/guard.sh" 2>&1; awk -F'\t' '$2 == "node-modules" { r = $4 " " $7 } END { print "last: " r }' "$L/runs.tsv"; }
echo 'project-dir:~/code/old' >> "$L/left-node-modules"
assert_line "$(again)" '^last: 2 ok$' "the next start goes on there without searching, and takes no other kind"
assert_missing "$L/left-node-modules" "a finished list is dropped"
budget 0 0 >/dev/null; touch -t 202001010000 "$L/left-node-modules"
assert_line "$(again)" '^last: 7 ok$' "a list older than a day is searched anew"
budget 0 0 >/dev/null; out="$(MODE=--report guard)"; printf '%s\n' "$out" | grep -q $'^node-modules\t1\t-\t-\t5\t0\t24\t1 timeout$' && ok "the report counts a run cut short" || fail "the report counts a run cut short" "$out"
# Free space falls by 1 GB during the step: another process wrote, so the gain says nothing.
echo 1048576 > "$TMP/df.drop"
is "$(budget 99 0)" "7 unclear" "a gain hidden by other writers is marked unclear"
echo 0 > "$TMP/df.drop"
is "$(budget 8 9)" "7 ok" "a slow search does not use up the budget"
cp "$TMP/docker.off" "$STUB/docker"
# A prune stopped by a build keeps what it freed: the gain counts, the step still comes back. Free space grows by 1 GB per reading.
prune_case() { reset; printf 'for id in "$@"; do case "$id" in docker-build-cache) printf "refused\\t%%s\\t%s\\n" "$id" ;; esac; done\n' "$1" > "$TMP/hang/disk-clean.sh"
  echo -1048576 > "$TMP/df.drop"
  env LT_DISK_LEARN_DIR="$L" LT_DISK_GUARD_LOW_GB=999999 LT_DISK_GUARD_PATH="$STUB:/usr/bin:/bin" bash "$TMP/hang/guard.sh" >/dev/null 2>&1; echo 0 > "$TMP/df.drop"
  awk -F'\t' '$2 == "docker-build-cache" { print $4, ($6 > 0 ? "gain" : "none"), $7 }' "$L/runs.tsv"; }
is "$(prune_case 'stopped: a Docker build started; what was pruned so far stays freed')" "0 gain busy" "a prune stopped halfway counts what it freed"
is "$(prune_case 'Docker is pulling, building or creating right now')" "0 none busy" "a prune that never started counts nothing"
t0=$(date +%s); learn run_group_killed 1 bash -c 'sleep 30 & sleep 30'; rc=$?
[ "$rc" = 142 ] && [ $(( $(date +%s) - t0 )) -lt 20 ] && ok "a time limit ends a script and its children" || fail "a time limit ends a script and its children" "rc $rc"

# The user's own exclusions.
rm -f "$STUB/df"
mkproject "$HOME/code/kept/wt" old; echo x > "$HOME/code/kept/wt/node_modules/.modules.yaml"; touch -t $OLD "$HOME/code/kept/wt/node_modules/pkg/index.js"
mkproject "$HOME/code/kept2" old; echo x > "$HOME/code/kept2/node_modules/.modules.yaml"; touch -t $OLD "$HOME/code/kept2/node_modules/pkg/index.js"
mkdir -p "$HOME/.config/lt-dev"; printf '# at work\n~/code/kept/   # a session\n' > "$HOME/.config/lt-dev/node-modules-keep"
assert_line "$(bash "$SCRIPTS/disk-clean.sh" --unattended "node-modules:$HOME/code/kept/wt/node_modules")" $'^refused\t.*node-modules-keep' "the executor honours the keep list"
reset; guard >/dev/null
assert_exists "$HOME/code/kept/wt/node_modules" "an excluded folder keeps its node_modules"
assert_missing "$HOME/code/kept2/node_modules" "a folder with a similar name does not"
# Every spelling of the same folder protects it: a line that silently misses costs the user the folder.
KEEP="$HOME/.config/lt-dev/node-modules-keep"; mkproject "$HOME/code/c#app" old; echo x > "$HOME/code/c#app/node_modules/.modules.yaml"; touch -t $OLD "$HOME/code/c#app/node_modules/pkg/index.js"
mkdir -p "$HOME/work"; ln -s "$HOME/code/kept" "$HOME/work/link"
keep_case() { printf "$1\n" > "$KEEP"; assert_line "$(bash "$SCRIPTS/disk-clean.sh" --dry-run --unattended "node-modules:$2/node_modules")" $'^refused\t.*node-modules-keep' "kept: $3"; }
keep_case '~/code/kept//' '~/code/kept/wt' "trailing slashes"
keep_case ' \t~/code/kept/wt \r' '~/code/kept/wt' "spaces around it, CRLF"
keep_case '~/code/kept/wt/node_modules/' '~/code/kept/wt' "the node_modules itself"
keep_case '~/code/c#app # mine' '~/code/c#app' "a # inside a name"
keep_case '~/work/link' '~/code/kept/wt' "a symlink to it"
[ -d "$HOME/CODE" ] && keep_case '~/Code/KEPT' '~/code/kept/wt' "another case on a case-insensitive disk"
printf '~/code/kept-no\n#~/code/kept\n~/code/kep\n' > "$KEEP"
assert_line "$(bash "$SCRIPTS/disk-clean.sh" --dry-run --unattended "node-modules:~/code/kept/wt/node_modules")" '^dry-run' "similar names and comments protect nothing"
assert_line "$(MODE=--report guard)" 'keep list.*~/code/kept-no' "the report names an entry that matches no folder"
if [ "$(id -u)" != 0 ]; then
  chmod 000 "$KEEP"; assert_line "$(bash "$SCRIPTS/disk-clean.sh" --dry-run --unattended "node-modules:~/code/kept/wt/node_modules")" $'^refused\t.*node-modules-keep' "an unreadable keep list protects everything"; chmod 644 "$KEEP"
fi
rm "$KEEP"

# An id is taken literally: `..` or a symlink on the way would get past every check that compares paths.
mkproject "$HOME/other/foo" old; echo x > "$HOME/other/foo/node_modules/.modules.yaml"; touch -t $OLD "$HOME/other/foo/node_modules/pkg/index.js"
mkdir -p "$HOME/code/x"; ln -s "$HOME/other/foo" "$HOME/code/moved"; ln -s "$HOME/code/kept" "$HOME/code/alias"
for t in '~/code/x/../kept/wt' '~/code/../other/foo' '~/code/./kept/wt' '~/code/moved' '~/code/alias/wt'; do
  reset; echo "node-modules:$t/node_modules" > "$L/left-node-modules"; guard >/dev/null
  [ -d "$HOME/code/kept/wt/node_modules" ] && [ -d "$HOME/other/foo/node_modules" ] && ok "a stored id cannot reach further: $t" || fail "a stored id cannot reach further: $t"
  mkproject "$HOME/code/kept/wt" old; mkproject "$HOME/other/foo" old
  for q in "$HOME/code/kept/wt" "$HOME/other/foo"; do echo x > "$q/node_modules/.modules.yaml"; touch -t $OLD "$q/node_modules/pkg/index.js"; done
done
for id in 'project-dir:~/code/alias/wt' 'project-dir:~/code/x/../kept/wt' 'project-dir:~/code/x/..' 'node-modules-all:~/code/alias/wt' 'node-modules-all:~/code/alias/'; do
  assert_line "$("${CLEAN[@]}" --dry-run "$id")" '^refused' "nor can a picked one: $id"; done
assert_line "$("${CLEAN[@]}" --dry-run 'project-dir:~/code/kept/wt/')" '^dry-run' "a trailing slash alone is fine"
rm -rf "$HOME/code/kept" "$HOME/code/kept2" "$HOME/code/c#app" "$HOME/work" "$HOME/other" "$HOME/code/x" "$HOME/code/moved" "$HOME/code/alias"

# Dry run and report change nothing.
reset; MODE=--dry-run LOW=999999 guard >/dev/null
assert_missing "$L/runs.tsv" "a dry run is not learned from"; assert_missing "$L/lock" "and takes no lock"
row 5 npm-cache 60 900; out="$(MODE=--report guard)"
assert_line "$out" $'^npm-cache\t1\t900\t60\t' "the report shows gain and time per step"
is "$(wc -l < "$TMP/calls.txt" | tr -d ' ')" 0 "the report runs nothing"
reset; mkdir "$L/lock"; echo $$ > "$L/lock/pid"; echo "/bin/bash $HOME/.local/share/lt-dev/guards/disk-cleanup-guard.sh" > "$TMP/ps.txt"
assert_line "$(guard)" 'already running' "two runs never overlap"
assert_exists "$L/lock/pid" "and the lock of the first one stays"
# After a crash or a reboot the pid in a leftover lock may belong to any other process.
echo 'sleep 60' > "$TMP/ps.txt"; assert_no_line "$(guard)" 'already running' "a lock whose pid now belongs to another process is taken over"
assert_missing "$L/lock" "and released after the run"
mkdir -p "$L/lock"
echo 999999 > "$L/lock/pid"; guard >/dev/null; assert_missing "$L/lock" "the lock of a dead run is taken over"

# Temporary folders are shown, never taken.
mkdir -p "$TMP/tmproot/left"; echo x > "$TMP/tmproot/left/f"
out="$(LT_DISK_TMP_ROOT="$TMP/tmproot" bash "$SCRIPTS/disk-audit.sh" --only temp --min-mb 0)"
assert_line "$out" $'^temp-dir:.*/left\tdata\t' "the audit lists temporary folders"
assert_line "$("${CLEAN[@]}" "temp-dir:$TMP/tmproot/left")" $'^refused\t' "the executor leaves them alone"
assert_no_line "$(LT_DISK_TMP_ROOT="$TMP/tmproot" bash "$SCRIPTS/disk-audit.sh" --auto --only temp --min-mb 0)" '^temp-dir' "the unattended audit does not even look"
stub du "echo du >> '$TMP/calls.txt'; exec /usr/bin/du \"\$@\""; : > "$TMP/calls.txt"
bash "$SCRIPTS/disk-audit.sh" --auto --only projects --no-sizes >/dev/null
grep -q '^du' "$TMP/calls.txt" && fail "--no-sizes measures nothing" || ok "--no-sizes measures nothing"
rm "$STUB/du"

# ---------------------------------------------------------------- guards
if [ "$(uname)" = Darwin ]; then
  echo "disk-guards.sh + guards"
  out="$(bash "$SCRIPTS/disk-guards.sh" install)"
  G="$HOME/.local/share/lt-dev/guards"
  assert_exists "$G/pnpm-store-guard.sh" "guard copied out of the plugin cache"
  assert_exists "$G/lib/disk-common.sh" "its library copied along"
  P="$HOME/Library/LaunchAgents/tech.lenne.lt-dev.pnpm-store-guard.plist"
  plutil -lint "$P" >/dev/null 2>&1 && ok "plist is valid" || fail "plist is valid"
  grep -q "$G/pnpm-store-guard.sh" "$P" && ok "plist points at the copy, not the plugin" || fail "plist points at the copy"
  grep -q 'launchctl bootstrap' "$TMP/calls.txt" && ok "agent loaded" || fail "agent loaded"
  PD="$HOME/Library/LaunchAgents/tech.lenne.lt-dev.docker-image-guard.plist"
  assert_exists "$G/docker-image-guard.sh" "docker image guard installed where a docker CLI exists"
  plutil -lint "$PD" >/dev/null 2>&1 && ok "docker guard plist is valid" || fail "docker guard plist is valid"
  grep -q '<integer>10</integer>' "$PD" && ok "docker guard runs five minutes after the mongo slot" || fail "docker guard minute"
  assert_line "$out" $'^docker-image-guard\t' "status lists the docker image guard"
  # A plain install killed the first cleanup run halfway through its audit (2026-12-25).
  touch "$TMP/running"; : > "$TMP/calls.txt"; echo old > "$G/disk-clean.sh"
  out="$(bash "$SCRIPTS/disk-guards.sh" install 2>&1)" && fail "install refuses while a guard runs" || ok "install refuses while a guard runs"
  assert_line "$out" 'is running; nothing changed' "install says why it stopped"
  grep -qE 'boot(out|strap)' "$TMP/calls.txt" && fail "a running guard is not reloaded" || ok "a running guard is not reloaded"
  [ "$(cat "$G/disk-clean.sh")" = old ] && ok "the files of a running guard stay" || fail "the files of a running guard stay"
  rm "$TMP/running"; bash "$SCRIPTS/disk-guards.sh" install >/dev/null
  cmp -s "$SCRIPTS/disk-clean.sh" "$G/disk-clean.sh" && ok "install refreshes the copies afterwards" || fail "install refreshes the copies afterwards"
  ls "$G"/*.new.* "$G"/lib/*.new.* >/dev/null 2>&1 && fail "no temporary copies left" || ok "no temporary copies left"

  export LT_DISK_GUARD_PATH="$STUB:/usr/bin:/bin"
  mkdir -p "$S/v10/files"; dd if=/dev/zero of="$S/v11/files/blob" bs=1048576 count=2 2>/dev/null
  out="$(bash "$G/pnpm-store-guard.sh")"
  assert_line "$out" 'nothing to do' "below the threshold nothing happens"
  echo "node /x/pnpm install" > "$TMP/ps.txt"
  out="$(LT_PNPM_STORE_GUARD_THRESHOLD_MB=1 bash "$G/pnpm-store-guard.sh" --force)"
  assert_line "$out" 'skipped, pnpm is writing' "guard waits for running installs"
  : > "$TMP/ps.txt"
  out="$(LT_PNPM_STORE_GUARD_THRESHOLD_MB=1 bash "$G/pnpm-store-guard.sh" 2>&1)"; debug guard "$out"
  assert_line "$out" 'v10: removed' "guard removes an older generation"
  assert_line "$out" 'v9: holds a global virtual store' "guard keeps a generation with links/"
  assert_line "$out" 'v12: newer than the active generation' "guard keeps a newer generation"
  assert_exists "$S/v12" "newer generation survives"
  out="$(LT_PNPM_STORE_GUARD_THRESHOLD_MB=1 bash "$G/pnpm-store-guard.sh")"
  assert_line "$out" 'last prune 0 d ago' "minimum interval between prunes"

  # A Node upgrade that drops the global pnpm must not silence the guard (2026-12-12 to 12-24).
  mv "$STUB/pnpm" "$STUB/pnpm.off"
  out="$(LT_PNPM_FALLBACK_DIRS="$TMP/none" bash "$G/pnpm-store-guard.sh")"
  assert_line "$out" 'WARNING: pnpm not found' "guard warns when pnpm is missing"
  mkdir -p "$TMP/brew"; cp "$STUB/pnpm.off" "$TMP/brew/pnpm"
  out="$(LT_PNPM_FALLBACK_DIRS="$TMP/brew" bash "$G/pnpm-store-guard.sh")"
  assert_no_line "$out" 'pnpm not found' "guard finds a pnpm outside the Node installation"
  mv "$STUB/pnpm.off" "$STUB/pnpm"

  # A generation newer than the pnpm on PATH is pruned by a matching pnpm from the Corepack cache.
  CP="$HOME/.cache/node/corepack/v1/pnpm/13.0.0/bin"; mkdir -p "$CP"; echo x > "$CP/pnpm.cjs"
  cp "$STUB/node" "$TMP/node.off"
  stub node "case \"\$*\" in *'13.0.0/bin/pnpm.cjs store path') echo \"\$HOME/Library/pnpm/store/v12\" ;; *'13.0.0/bin/pnpm.cjs store prune') echo 'Removed 5 files'; echo pruned-v12 >> '$TMP/calls.txt' ;; esac"
  out="$(LT_PNPM_STORE_GUARD_THRESHOLD_MB=1 bash "$G/pnpm-store-guard.sh" --force 2>&1)"
  grep -q pruned-v12 "$TMP/calls.txt" && ok "guard prunes a newer generation with its own pnpm" || fail "guard prunes a newer generation with its own pnpm" "$out"
  cp "$TMP/node.off" "$STUB/node"; rm -rf "$HOME/.cache/node"

  # The cleanup guard deletes without asking, so only an install that names it turns it on.
  PC="$HOME/Library/LaunchAgents/tech.lenne.lt-dev.disk-cleanup-guard.plist"
  assert_missing "$PC" "a plain install leaves the cleanup guard off"
  grep -q 'disk-cleanup-guard' <<< "$(grep -E 'launchctl (enable|bootstrap)' "$TMP/calls.txt")" && fail "a plain install never loads the cleanup guard" || ok "a plain install never loads the cleanup guard"
  assert_line "$(bash "$SCRIPTS/disk-guards.sh" status)" $'^disk-cleanup-guard\toff' "status names it as off"
  bash "$SCRIPTS/disk-guards.sh" install disk-cleanup-guard >/dev/null
  assert_exists "$PC" "an install that names it turns it on"
  grep -q '<key>Hour</key>' "$PC" && fail "it starts every hour" || ok "it starts every hour"
  assert_exists "$G/lib/disk-learn.sh" "the learning library is installed"
  grep -q 'launchctl enable .*disk-cleanup-guard' "$TMP/calls.txt" && ok "and lifts an earlier switch-off" || fail "and lifts an earlier switch-off"
  printf '\t\t"tech.lenne.lt-dev.disk-cleanup-guard" => disabled\n' > "$TMP/disabled.txt"; : > "$TMP/calls.txt"; echo stale > "$G/disk-cleanup-guard.sh"
  assert_line "$(bash "$SCRIPTS/disk-guards.sh" install)" $'^disk-cleanup-guard\tinstalled, switched off' "a switched-off guard stays off on a plain install"
  grep -qE 'launchctl (enable|bootstrap) .*disk-cleanup-guard' "$TMP/calls.txt" && fail "nothing loads it" || ok "nothing loads it"
  cmp -s "$SCRIPTS/guards/disk-cleanup-guard.sh" "$G/disk-cleanup-guard.sh" && ok "its copy is refreshed all the same" || fail "its copy is refreshed all the same"
  rm "$TMP/disabled.txt"

  # Plenty of space -> only what an install restores; little space -> caches too.
  assert_exists "$G/disk-audit.sh" "audit copied next to the guards"
  mkproject "$HOME/code/stale-auto" old; touch -t $OLD "$HOME/code/stale-auto/node_modules/pkg/index.js"; echo x > "$HOME/code/stale-auto/node_modules/.modules.yaml"
  mkdir -p "$HOME/code/stale-auto/dist"; echo x > "$HOME/code/stale-auto/dist/x"
  mkproject "$HOME/code/stale-edited" old; echo x > "$HOME/code/stale-edited/node_modules/.modules.yaml"; touch -t $OLD "$HOME/code/stale-edited/node_modules/.modules.yaml"
  mkproject "$HOME/code/stale-nolock" old nolock; touch -t $OLD "$HOME/code/stale-nolock/node_modules/pkg/index.js"; echo x > "$HOME/code/stale-nolock/node_modules/.modules.yaml"
  mkdir -p "$HOME/.npm" "$HOME/Downloads"; echo x > "$HOME/Downloads/keep.dmg"; : > "$TMP/calls.txt"
  out="$(LT_DISK_GUARD_MIN_MB=0 LT_DISK_GUARD_LOW_GB=0 bash "$G/disk-cleanup-guard.sh" --dry-run)"; debug cleanup "$out"
  assert_exists "$HOME/code/stale-auto/node_modules" "dry-run changes nothing"
  out="$(LT_DISK_GUARD_MIN_MB=0 LT_DISK_GUARD_LOW_GB=0 bash "$G/disk-cleanup-guard.sh")"; debug cleanup "$out"
  assert_missing "$HOME/code/stale-auto/node_modules" "cleanup guard removes stale node_modules"
  assert_exists "$HOME/code/stale-nolock/node_modules" "cleanup guard keeps node_modules without a lockfile"
  assert_exists "$HOME/code/stale-edited/node_modules" "cleanup guard keeps hand-edited node_modules"
  assert_exists "$HOME/code/stale-auto/dist/x" "cleanup guard keeps build output"
  assert_exists "$HOME/Downloads/keep.dmg" "cleanup guard never touches downloads"
  grep -q 'npm cache clean' "$TMP/calls.txt" && fail "caches stay while space is plentiful" || ok "caches stay while space is plentiful"
  grep -qE 'docker rm |volume rm|simctl' "$TMP/calls.txt" && fail "containers and all volumes stay" || ok "containers and all volumes stay"
  out="$(LT_DISK_GUARD_MIN_MB=0 LT_DISK_GUARD_LOW_GB=999999 bash "$G/disk-cleanup-guard.sh")"; debug cleanup "$out"
  grep -q 'npm cache clean' "$TMP/calls.txt" && ok "caches go when space is low" || fail "caches go when space is low" "$out"
  grep -qE 'docker rm |volume rm' "$TMP/calls.txt" && fail "volumes stay when space is low" || ok "volumes stay when space is low"
  : > "$TMP/calls.txt"
  out="$(LT_DISK_GUARD_MIN_MB=0 LT_DISK_GUARD_LOW_GB=999999 bash "$G/disk-cleanup-guard.sh")"
  grep -q 'npm cache clean' "$TMP/calls.txt" && fail "caches are cleared at most every 3 days" || ok "caches are cleared at most every 3 days"

  out="$(bash "$SCRIPTS/disk-guards.sh" uninstall)"
  assert_missing "$P" "uninstall removes the agent"; assert_missing "$G" "uninstall removes the copies"
fi

if [ "$(uname)" = Darwin ]; then
  echo "Spotlight"
  assert_no_line "$("${AUDIT[@]}")" '^spotlight-hung' "a Spotlight that answers is not listed"
  assert_line "$("${CLEAN[@]}" spotlight-hung)" $'^refused\tspotlight-hung' "a Spotlight that answers is not restarted"
  touch "$TMP/mds-hung"; : > "$TMP/calls.txt"
  assert_line "$(bash "$SCRIPTS/disk-audit.sh" --no-large-files)" $'^spotlight-hung\thealth\t0' "a hung Spotlight is listed despite --min-mb"
  assert_line "$("${CLEAN[@]}" --dry-run spotlight-hung)" $'^dry-run\tspotlight-hung' "dry run names the restart"
  assert_no_line "$(cat "$TMP/calls.txt")" 'spotlight-restart' "audit and dry run restart nothing"
  touch "$TMP/dialog-cancelled"
  assert_line "$("${CLEAN[@]}" spotlight-hung)" $'^failed\tspotlight-hung\t.*sudo killall mds' "a cancelled dialog fails with the manual command"
  rm "$TMP/dialog-cancelled"
  assert_line "$("${CLEAN[@]}" spotlight-hung)" $'^ok\tspotlight-hung' "a hung Spotlight is restarted and answers"
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
