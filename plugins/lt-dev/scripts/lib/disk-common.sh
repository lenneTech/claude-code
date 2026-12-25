#!/usr/bin/env bash
# disk-common.sh — shared helpers for disk-audit.sh, disk-clean.sh and the disk guards.
#
# Every safety decision lives here exactly once, so the audit that PROPOSES a deletion and the
# executor that PERFORMS it can never disagree about what "stale", "in use" or "safe to lose"
# means. Pure bash + BSD/GNU coreutils; no node, no jq.
#
# Source it, do not execute it:
#   . "$(dirname "${BASH_SOURCE[0]}")/lib/disk-common.sh"

# Numbers are parsed and printed with "." as the decimal point. Under a German locale awk
# reads "21.18GB" as 21, which turned a 21.18 GB Docker cache into 21000 MB (caught by the tests).
export LC_ALL=C

# ---------------------------------------------------------------- portability

# mtime_of <path> — epoch seconds, 0 when missing.
# GNU first: on Linux `stat -f` means FILESYSTEM status and answers "%m" with garbage instead of
# failing, so a BSD-first chain never reached its fallback there (CI on ubuntu, 2026-10-05).
mtime_of() {
  local m
  [ -e "$1" ] || { echo 0; return; }
  m=$(stat -c %Y "$1" 2>/dev/null) || m=$(stat -f %m "$1" 2>/dev/null)
  case "$m" in ''|*[!0-9]*) echo 0 ;; *) echo "$m" ;; esac
}

# day_of <epoch> — YYYY-MM-DD.
day_of() {
  date -r "$1" +%Y-%m-%d 2>/dev/null || date -d "@$1" +%Y-%m-%d 2>/dev/null || echo "?"
}

# size_mb <path> — allocated size in MB (du counts APFS clones in full; see free_mb).
size_mb() {
  local kb
  kb=$({ du -sk "$1" 2>/dev/null || true; } | awk '{print $1 + 0}')
  echo $(( ${kb:-0} / 1024 ))
}

# free_mb — free space on the volume holding $HOME. This, not du, is what a cleanup must be
# measured against: pnpm imports node_modules as APFS clones, so du counts shared blocks twice.
free_mb() { df -Pk "$HOME" | awk 'NR==2 {print int($4 / 1024)}'; }  # -P: GNU wraps long device names otherwise

# to_mb <docker size string> — "21.18GB" / "512MB" / "3.2kB" / "0B" → integer MB.
to_mb() {
  awk -v s="$1" 'BEGIN {
    n = s + 0; u = s; sub(/^[0-9.]+/, "", u)
    f = (u ~ /^[Tt]/) ? 1000000 : (u ~ /^[Gg]/) ? 1000 : (u ~ /^[Mm]/) ? 1 : 0
    printf "%d", n * f + 0.5
  }'
}

# tilde <path> — replace $HOME with ~ (shorter output, no personal paths in reports).
tilde() { case "$1" in "$HOME"*) echo "~${1#"$HOME"}" ;; *) echo "$1" ;; esac; }

# untilde <path> — expand a leading ~ again.
untilde() { case "$1" in "~"*) echo "$HOME${1#"~"}" ;; *) echo "$1" ;; esac; }

# ---------------------------------------------------------------- processes

# disk_proc_init — command lines and working directories of all running processes,
# captured once per run. A project is "in use" when either names a path inside it: a dev
# server started with relative paths shows up only through its cwd.
#
# Two self-matches have to be kept out, and both bit (2026-10-03):
# - The audit's and executor's own command lines name the very paths being checked.
# - The matcher itself: a snapshot taken on the left of a pipe runs CONCURRENTLY with the awk or
#   grep on the right, whose arguments contain the path — so every path read as "in use", the
#   audit never reported a stale node_modules, and `_npx` was always refused. The snapshot is
#   therefore captured once, in the current shell, before any matcher process exists, and the
#   matchers read it from a here-string.
_DISK_PROC_SNAPSHOT=""
disk_proc_init() {
  [ -n "$_DISK_PROC_SNAPSHOT" ] && return 0
  _DISK_PROC_SNAPSHOT="$(ps -Ao command= 2>/dev/null | grep -v -e 'disk-clean\.sh' -e 'disk-audit\.sh')
$(lsof -nP -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')
."
}

# path_in_use <dir> — 0 when a running process references <dir> or anything below it.
path_in_use() {
  local dir="${1%/}"
  disk_proc_init
  awk -v d="$dir" '
    index($0, d "/") || index($0, d " ") || $0 == d || substr($0, length($0) - length(d) + 1) == d { hit = 1 }
    END { exit !hit }' <<< "$_DISK_PROC_SNAPSHOT"
}

# proc_mentions <fixed-string> — 0 when a running process command line or cwd contains it.
proc_mentions() {
  disk_proc_init
  grep -qF -- "$1" <<< "$_DISK_PROC_SNAPSHOT"
}

# store_writers — command lines of running pnpm processes that write to the store. `pnpm run …`
# and dev servers do not count; a bare `pnpm` does (it means install).
store_writers() {
  local procs
  procs="$(ps -Ao command= 2>/dev/null)"
  printf '%s\n' "$procs" | awk '
    BEGIN {
      n = split("install i add update up upgrade fetch dedupe remove rm uninstall un dlx import rebuild rb link ln", w, " ")
      for (k = 1; k <= n; k++) writes[w[k]] = 1
    }
    {
      for (f = 1; f <= NF; f++) {
        base = $f; sub(/.*\//, "", base)
        if (base == "pnpx") { print; next }
        if (base ~ /^pnpm(\.cjs|\.mjs|\.js)?$/) {
          if (f == NF) { print; next }
          for (g = f + 1; g <= NF; g++) if ($g in writes) { print; next }
          next
        }
      }
    }'
}

# ---------------------------------------------------------------- docker

# docker_busy — command lines of running processes that pull, build or create images or
# containers: the docker CLI and its compose / buildx plugins with such a verb, `gitlab-runner
# exec` and `act`. An image guard skips while one runs: it could remove an image a pull has just
# fetched, before the container that needs it exists. Read-only verbs (`exec`, `logs`, `ps`,
# `compose logs -f` …) do not count, so a terminal that follows logs all day blocks nothing.
# Only argv[0] is matched: the CLI and runners are single binaries, and a wrapper shell such
# as `bash -c "docker pull x"` has the docker process as its own child line anyway.
docker_busy() {
  local procs
  procs="$(ps -Ao command= 2>/dev/null)"
  printf '%s\n' "$procs" | awk '
    BEGIN {
      n = split("-c --context -H --host --config -l --log-level -f --file -p --project-name --profile --env-file --project-directory --ansi --progress --parallel", v, " ")
      for (k = 1; k <= n; k++) valued[v[k]] = 1
      n = split("pull build bake load import run create up", b, " ")
      for (k = 1; k <= n; k++) busy[b[k]] = 1
      n = split("compose buildx image container", g, " ")
      for (k = 1; k <= n; k++) group[g[k]] = 1
    }
    {
      base = $1; sub(/.*\//, "", base)
      if (base == "act") { print; next }
      if (base == "gitlab-runner") { if ($2 == "exec") print; next }
      if (base !~ /^(docker|com\.docker\.cli|docker-compose|docker-buildx)$/) next
      grp = ""; verb = ""
      for (f = 2; f <= NF; f++) {
        if ($f ~ /^-/) { if ($f in valued) f++; continue }
        if (grp == "" && ($f in group)) { grp = $f; continue }
        verb = $f; break
      }
      if (verb in busy) print
    }'
}

# docker_public_ref <ref> — true when the reference names a public registry. A company registry (GitLab,
# Harbor) expires tags and digests by its own retention rules and needs a login, so the local copy of
# such an image can be the last one. The first path part is a registry host when it holds a dot or a
# colon or is "localhost"; anything else is Docker Hub.
docker_public_ref() {
  local host="${1%%/*}"
  case "$1" in */*) ;; *) return 0 ;; esac
  case "$host" in
    docker.io|index.docker.io|registry-1.docker.io|ghcr.io|quay.io|gcr.io|mcr.microsoft.com|public.ecr.aws|registry.k8s.io|docker.n8n.io) return 0 ;;
    localhost|*.*|*:*) return 1 ;;
  esac
  return 0
}

# docker_unused_images — every image no container references, running or stopped, one line each:
#   <origin> TAB <image id> TAB <size bytes> TAB <tag count> TAB <created YYYY-MM-DD> TAB <refs>
# <origin> is "pulled" for an image from a public registry, "private" for one from any other registry
# (docker_public_ref), "local" for everything else: a build, a `docker load`, an origin Docker did not
# record. <refs> are the tags (or, untagged, the
# repo@digest names) to remove the image by, space-separated.
#
# "From a registry" is NOT "RepoDigests set". Under the containerd image store (Docker Desktop's
# default) a locally built image carries a RepoDigest too: measured 2026-11-07 on Docker 29.8,
# every one of 15 images had exactly one, a `docker compose build` among them. The store records
# the origin in Identity instead, Identity.Pull for a pull and Identity.Build for a build. With
# the classic image store a build gets no RepoDigest, so there RepoDigests is the signal. An image
# that was built at all, or whose origin is unknown, is "local".
#
# The never-empty fields come first: `read` with IFS=tab folds consecutive tabs, so an empty tag
# list may only be followed by the digest list it stands in for.
docker_unused_images() {
  local containerd=0 cids used imgs rows fmt id ident ndig size ntags created tags digests refs ref origin
  docker info --format '{{json .DriverStatus}}' 2>/dev/null | grep -q 'io.containerd.snapshotter' && containerd=1
  cids="$(docker ps -aq 2>/dev/null)"
  # shellcheck disable=SC2086  # container and image ids are plain hex words
  used="$([ -n "$cids" ] && docker inspect -f '{{.Image}}' $cids 2>/dev/null | sort -u)"
  imgs="$(docker images -q --no-trunc 2>/dev/null | sort -u)"
  [ -n "$imgs" ] || return 0
  fmt='{{.Id}}{{"\t"}}{{json .Identity}}{{"\t"}}{{len .RepoDigests}}{{"\t"}}{{.Size}}{{"\t"}}{{len .RepoTags}}{{"\t"}}{{.Created}}{{"\t"}}{{join .RepoTags " "}}{{"\t"}}{{join .RepoDigests " "}}'
  # shellcheck disable=SC2086
  rows="$(docker image inspect -f "$fmt" $imgs 2>/dev/null)"
  if [ -z "$rows" ] && [ "$containerd" = 0 ]; then
    # A Docker without the Identity field fails the whole template; the classic store needs only RepoDigests.
    fmt="${fmt/'{{json .Identity}}'/null}"
    # shellcheck disable=SC2086
    rows="$(docker image inspect -f "$fmt" $imgs 2>/dev/null)"
  fi
  while IFS=$'\t' read -r id ident ndig size ntags created tags digests; do
    [ -n "$id" ] || continue
    grep -qxF "$id" <<< "$used" && continue
    origin=local
    case "$ident" in
      *'"Build"'*) ;;
      *'"Pull"'*) origin=pulled ;;
      *) [ "$containerd" = 0 ] && [ "${ndig:-0}" -gt 0 ] 2>/dev/null && origin=pulled ;;
    esac
    refs="$tags"; [ -n "$refs" ] || refs="$digests"
    if [ "$origin" = pulled ]; then
      for ref in $tags $digests; do docker_public_ref "$ref" || { origin=private; break; }; done
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$origin" "$id" "${size:-0}" "${ntags:-0}" "${created:0:10}" "$refs"
  done <<< "$rows"
}

# docker_pulled_unused — "<image id> TAB <size bytes> TAB <refs>" for every unused image pulled from
# a public registry: the candidates of the image guard and the `docker-images` id, which remove only
# those docker_prove_restorable confirms. A local build or a private image never appears, nor does an image listed in ~/.config/lt-dev/docker-image-keep: one reference prefix per line
# (`postgres:18`, `chrislusf/seaweedfs`), for images that must be there without a network.
docker_pulled_unused() {
  local keep="$HOME/.config/lt-dev/docker-image-keep"
  [ -f "$keep" ] || keep=/dev/null
  docker_unused_images | awk -F'\t' -v keep="$keep" '
    BEGIN { OFS = "\t"; while ((getline l < keep) > 0) { sub(/^[ \t]+/, "", l); sub(/[ \t\r]*(#.*)?$/, "", l); if (l != "") k[++n] = l } }
    $1 == "pulled" && $6 != "" {
      m = split($6, r, " ")
      for (i = 1; i <= m; i++) for (j = 1; j <= n; j++) if (index(r[i], k[j]) == 1) next
      print $2, $3, $6
    }'
}

# run_killed <seconds> <command...> — like run_limited, for a command that ignores SIGALRM, as the Docker
# CLI does: a parent process kills it. One lookup on a registry that keeps the connection open without
# answering would otherwise block the guard, and with it every later run, for good.
run_killed() {
  perl -e '$t = shift; $p = fork; defined $p or exit 127; if (!$p) { exec @ARGV; exit 127 }
    $SIG{ALRM} = sub { kill "KILL", $p; waitpid $p, 0; exit 142 }; alarm $t; waitpid $p, 0;
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$@"
}

# run_group_killed <seconds> <command...> — like run_killed, for a script: it ends the children too.
run_group_killed() {
  perl -e '$t = shift; $p = fork; defined $p or exit 127; if (!$p) { setpgrp(0, 0); exec @ARGV; exit 127 }
    $SIG{ALRM} = sub { kill "KILL", -$p; waitpid $p, 0; exit 142 }; alarm $t; waitpid $p, 0;
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$@"
}

# refs_still_name <image id> <ref>... — true when every reference still points to that image. Asked right
# before a removal by name: a build that finished during the registry lookups may have taken the tag over.
refs_still_name() {
  local id="$1" ref; shift
  for ref in "$@"; do
    [ "$(docker image inspect -f '{{.Id}}' "$ref" 2>/dev/null)" = "$id" ] || return 1
  done
}

# registry_serves <repo@digest> — true when the registry serves this exact digest right now. Docker Hub is
# asked anonymously with HEAD, which does not count as a pull: `docker manifest inspect` does, and two
# runs over 45 images used up the hourly limit of 100, so every later pull failed (2026-12-25).
registry_serves() {
  local repo="${1%@*}" digest="${1##*@}" first token
  case "$1" in *@sha256:*) ;; *) return 1 ;; esac
  first="${repo%%/*}"
  case "$repo" in
    docker.io/*|index.docker.io/*|registry-1.docker.io/*) repo="${repo#*/}" ;;
    */*) case "$first" in *.*|*:*|localhost) run_killed "${LT_DISK_REGISTRY_SECONDS:-40}" docker manifest inspect "$1" >/dev/null 2>&1; return ;; esac ;;
  esac
  case "$repo" in */*) ;; *) repo="library/$repo" ;; esac
  token="$(curl -fsS -m 20 "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$repo:pull" 2>/dev/null |
    sed -nE 's/.*"token" ?: ?"([^"]+)".*/\1/p')"
  [ -n "$token" ] || return 1
  curl -fsS -m 20 -I -o /dev/null -H "Authorization: Bearer $token" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
    "https://registry-1.docker.io/v2/$repo/manifests/$digest" 2>/dev/null
}

# docker_prove_restorable — reads docker_pulled_unused lines, prints each with "yes" or "no" in front:
# "yes" when the registry still serves the exact digest right now. A tag proves nothing, because it can
# point to another build by now; without a network every answer is "no", so nothing is deleted. Eight at
# a time, because one lookup can take 20 s.
docker_prove_restorable() {
  local id size refs i=0
  while IFS=$'\t' read -r id size refs; do
    [ -n "$id" ] || continue
    (
      proof=no
      for digest in $(docker image inspect -f '{{join .RepoDigests " "}}' "$id" 2>/dev/null); do
        registry_serves "$digest" && { proof=yes; break; }
      done
      printf '%s\t%s\t%s\t%s\n' "$proof" "$id" "$size" "$refs"
    ) &
    i=$((i + 1)); [ $((i % 8)) -eq 0 ] && wait
  done
  wait
}

# ---------------------------------------------------------------- projects

# git_root_of <dir> — nearest directory at or above <dir> that holds .git (dir or file).
git_root_of() {
  local d="$1"
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    [ -e "$d/.git" ] && { echo "$d"; return 0; }
    d="$(dirname "$d")"
  done
  return 1
}

# git_index_of <repo-root> — path of the index file, also for linked worktrees (.git is a file).
git_index_of() {
  local root="$1" g
  if [ -d "$root/.git" ]; then echo "$root/.git/index"; return; fi
  g="$(sed -n 's/^gitdir: //p' "$root/.git" 2>/dev/null)"
  [ -z "$g" ] && return
  case "$g" in /*) ;; *) g="$root/$g" ;; esac
  echo "$g/index"
}

# in_linked_worktree <dir> — 0 when <dir> belongs to a `git worktree add` checkout (.git is a file
# that points into .git/worktrees/; a submodule points into .git/modules/).
in_linked_worktree() {
  local root
  root="$(git_root_of "$1")" && [ -f "$root/.git" ] && grep -q '/worktrees/' "$root/.git"
}

# stale_limit <dir> — days without a change after which a project counts as stale.
STALE_DAYS=90
WORKTREE_DAYS=14
stale_limit() { if in_linked_worktree "$1"; then echo "$WORKTREE_DAYS"; else echo "$STALE_DAYS"; fi; }

# project_last_touched <project-dir> — newest mtime of the signals that move when someone works
# on the project: its package.json, its lockfile and the git index of its repository.
project_last_touched() {
  local dir="$1" newest=0 m f root
  for f in "$dir/package.json" "$dir/pnpm-lock.yaml" "$dir/package-lock.json" "$dir/yarn.lock"; do
    m=$(mtime_of "$f"); [ "$m" -gt "$newest" ] && newest=$m
  done
  if root="$(git_root_of "$dir")"; then
    m=$(mtime_of "$(git_index_of "$root")"); [ "$m" -gt "$newest" ] && newest=$m
  fi
  echo "$newest"
}

# has_lockfile <project-dir> — a lockfile in the project or in its workspace root (≤ 2 levels up).
has_lockfile() {
  local d="$1" f
  for _ in 0 1 2; do
    for f in pnpm-lock.yaml package-lock.json yarn.lock bun.lock bun.lockb; do
      [ -f "$d/$f" ] && return 0
    done
    d="$(dirname "$d")"
  done
  return 1
}

# git_tracks_files <dir> — 0 when git tracks a file inside <dir>, so it is no plain install or build
# result: a committed dist/ would show up as deleted, and uncommitted edits in it would be lost.
# A repository git cannot read (a worktree whose main checkout is gone) counts as tracking.
git_tracks_files() {
  local parent out
  parent="$(dirname "$1")"
  git_root_of "$parent" >/dev/null || return 1
  out="$(git -C "$parent" ls-files -- "$(basename "$1")" 2>/dev/null)" || return 0
  [ -n "$out" ]
}

# node_modules_reproducible <node_modules> — 0 when an install restores exactly this directory: a
# lockfile exists and nobody edited a file (a debugging patch, say, that exists nowhere else).
# The marker a package manager writes at the end of an install is not enough to tell: the next
# install renews it and keeps the edit. What no install resets is the time inside one package. Its
# files are created together and keep an older content time (mtime), so a file whose content is
# younger than the first inode change (ctime) of its package was written afterwards. Later installs
# only chmod bin files, which moves ctime alone. Also kept: files younger than the marker, files
# pnpm did not link in, and, without a marker, any regular file (bun writes none; a pnpm workspace
# package holds only links). Generated .bin scripts and tool caches in dot directories do not count.
# A tree copied or restored with its timestamps is kept as well, because its ctimes only date the
# copy. Its marker shows that until the next install, its directories for good: they are older than
# the files in them (all of them after a copy, under 1 % in eight real installs).
# Not detectable: an edit within a minute of the install, or one in a tree copied without timestamps.
node_modules_reproducible() {
  local nm="$1" marker="" f opt=-f fmt='%m|%c|%N'
  has_lockfile "$(dirname "$nm")" || return 1
  stat -c %Y / >/dev/null 2>&1 && { opt=-c; fmt='%Y|%Z|%n'; }
  for f in .modules.yaml .package-lock.json .yarn-integrity; do [ -f "$nm/$f" ] && { marker="$f"; break; }; done
  # Relative paths: a "[id]" in the project path would otherwise be read as a pattern. Any failure
  # on the way (pipefail) means something was not looked at, so the directory stays.
  (
    set -o pipefail
    cd "$nm" 2>/dev/null || exit 1
    pnpm=0; [ -d .pnpm ] && pnpm=1
    { [ -z "$marker" ] || stat "$opt" "f|$fmt" "./$marker"
      find . \( -path './.*' ! -path './.pnpm' ! -path './.pnpm/*' \) -prune -o -name .bin -prune -o \
        -type d -exec stat "$opt" "d|$fmt" {} + -o \
        -type f ! -path './.pnpm/lock.yaml' -exec stat "$opt" "f|$fmt" {} +
    } 2>/dev/null | awk -F'|' -v marker="$marker" -v pnpm="$pnpm" '
      function keep() { bad = 1; exit }
      NF < 4 || $1 !~ /^[df]$/ || $2 !~ /^[0-9]+$/ || $3 !~ /^[0-9]+$/ { keep() }
      $1 == "d" { dir[substr($0, length($2) + length($3) + 5)] = $2; next }
      marker == "" { keep() }
      !seen { seen = 1; limit = $2; if ($3 > $2 + 60) keep(); next }
      {
        path = substr($0, length($2) + length($3) + 7)   # behind "f|<mtime>|<ctime>|./"
        if ($2 > limit || (pnpm && path !~ /^\.pnpm\//)) keep()
        pre = ""; rest = path
        while ((i = index(rest, "node_modules/")) > 0) { pre = pre substr(rest, 1, i + 12); rest = substr(rest, i + 13) }
        n = split(rest, a, "/"); pkg = pre a[1]; if (a[1] ~ /^@/ && n > 2) pkg = pkg "/" a[2]
        if (!(pkg in born) || $3 < born[pkg]) born[pkg] = $3
        if (!(pkg in last) || $2 > last[pkg]) last[pkg] = $2
        d = "./" path; sub(/\/[^\/]*$/, "", d)
        if (!(d in first) || $3 < first[d]) first[d] = $3
      }
      END {
        if (!bad) for (p in born) if (last[p] > born[p] + 60) bad = 1
        for (d in first) { dirs++; if (dir[d] + 60 < first[d]) older++ }
        exit (bad || older * 2 > dirs)
      }'
  )
}

# node_modules_kept <project-dir> — true when the user excluded it: ~/.config/lt-dev/node-modules-keep holds
# one folder per line (~ allowed, # at the start or after a space is a comment) and covers everything
# below it, for example the worktrees of a session that is still at work. Folders are compared by
# identity as well as by name, so a symlink or another case still protects; a list that cannot be read
# protects everything.
node_modules_kept() {
  local keep="$HOME/.config/lt-dev/node-modules-keep" line d
  [ -e "$keep" ] || return 1
  [ -r "$keep" ] || return 0
  while IFS= read -r line; do
    case "$1/" in "$line"/*) return 0 ;; esac
    d="$1"
    while [ -e "$line" ] && [ "${#d}" -gt 1 ]; do
      [ "$d" -ef "$line" ] && return 0
      case "$d" in */*) d="${d%/*}" ;; *) break ;; esac
    done
  done < <(node_modules_keep_list)
  return 1
}

# node_modules_keep_list — the folders of that file, one absolute path per line.
node_modules_keep_list() {
  local keep="$HOME/.config/lt-dev/node-modules-keep" line
  [ -r "$keep" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in '#'*) continue ;; esac
    line="${line%%[[:space:]]#*}"; line="${line%"${line##*[![:space:]]}"}"
    while [ "${line%/}" != "$line" ]; do line="${line%/}"; done
    line="${line%/node_modules}"
    [ -n "$line" ] && untilde "$line"
  done < "$keep"
  return 0
}

# git_safety <dir> — one word describing what deleting <dir> would lose:
#   no-git        no repository at all
#   safe          has a remote, nothing uncommitted (node_modules ignored), nothing unpushed
#   no-remote     commits exist only here
#   dirty:N       N uncommitted paths
#   unpushed:N    N commits not on any remote branch
git_safety() {
  local dir="$1" dirty unpushed
  [ -e "$dir/.git" ] || { echo "no-git"; return; }
  dirty=$(git -C "$dir" status --porcelain 2>/dev/null | grep -cv 'node_modules')
  [ "$dirty" -gt 0 ] && { echo "dirty:$dirty"; return; }
  if [ -z "$(git -C "$dir" remote 2>/dev/null)" ]; then
    if git -C "$dir" rev-parse -q --verify HEAD >/dev/null 2>&1; then echo "no-remote"; else echo "no-git"; fi
    return
  fi
  unpushed=$(git -C "$dir" log --oneline --branches --not --remotes 2>/dev/null | wc -l | tr -d ' ')
  [ "$unpushed" -gt 0 ] && { echo "unpushed:$unpushed"; return; }
  echo "safe"
}

# ---------------------------------------------------------------- pnpm

# ensure_pnpm_on_path — finds a pnpm that is not installed next to the active Node. Global packages
# belong to one Node version: after a Node upgrade that did not carry them over, pnpm was gone from
# that directory and the store guard did nothing for 13 days (2026-12-12 to 12-24).
ensure_pnpm_on_path() {
  local d
  command -v pnpm >/dev/null 2>&1 && return 0
  while IFS= read -r d; do
    if [ -n "$d" ] && [ -x "$d/pnpm" ]; then PATH="$PATH:$d"; export PATH; return 0; fi
  done <<< "$(printf '%s\n' "${LT_PNPM_FALLBACK_DIRS:-${PNPM_HOME:-$HOME/Library/pnpm}:$HOME/.local/share/pnpm:/opt/homebrew/bin:/usr/local/bin}" | tr ':' '\n')"
  return 1
}

# pnpm_script_for_generation <vN> — a pnpm from the Corepack cache whose store is that generation.
# Projects pin their pnpm, so the store in daily use can be newer than the pnpm on PATH. Only
# versions already on disk are asked, newest first and one per major; nothing is downloaded.
pnpm_script_for_generation() {
  local base="$HOME/.cache/node/corepack/v1/pnpm" v f p seen=" "
  [ -d "$base" ] || return 1
  # shellcheck disable=SC2010,SC2045  # the directory names are version numbers
  for v in $(ls "$base" | grep -E '^[0-9]+[.][0-9]+[.][0-9]+$' | sort -t. -k1,1nr -k2,2nr -k3,3nr); do
    case "$seen" in *" ${v%%.*} "*) continue ;; esac
    seen="$seen${v%%.*} "
    for f in "$base/$v/bin/pnpm.cjs" "$base/$v/bin/pnpm.mjs"; do
      [ -f "$f" ] || continue
      p="$(cd "$HOME" && node "$f" store path 2>/dev/null)"
      [ -n "$p" ] && [ "$(basename "$p")" = "$1" ] && { echo "$f"; return 0; }
      break
    done
  done
  return 1
}

# pnpm_active_generation — "v11" etc. for the pnpm on PATH, empty when pnpm is unavailable.
# Run from $HOME so a project's packageManager pin cannot switch the version under us.
pnpm_active_generation() {
  local p
  p="$(cd "$HOME" && pnpm store path 2>/dev/null)" || return 0
  [ -n "$p" ] && basename "$p"
}

# pnpm_store_root — the directory holding the v<N> generations.
pnpm_store_root() {
  local p
  p="$(cd "$HOME" && pnpm store path 2>/dev/null)"
  if [ -n "$p" ]; then dirname "$p"; else echo "$HOME/Library/pnpm/store"; fi
}

# ---------------------------------------------------------------- playwright

# playwright_referenced_revisions — every browser revision named by a LIVE Playwright install.
# A dir in the browser cache whose revision is absent here is garbage. Matching the quoted
# revision anywhere in browsers.json also honours per-OS revisionOverrides (WebKit), so the
# check errs towards keeping a browser, never towards deleting a needed one.
playwright_referenced_revisions() {
  local links="$1/.links" f core
  [ -d "$links" ] || return 0
  for f in "$links"/*; do
    [ -f "$f" ] || continue
    core="$(cat "$f")"
    [ -f "$core/browsers.json" ] && grep -oE '"[0-9]{3,6}"' "$core/browsers.json" | tr -d '"'
  done | sort -u
}

# ---------------------------------------------------------------- Spotlight

# run_limited <seconds> <command...> — ends the command after that time (exit code 142).
# macOS ships no `timeout`; the alarm survives the exec.
run_limited() { { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; } 2>/dev/null; }

# spotlight_hung — two metadata queries in a row get no answer. macOS waits for this service when
# it saves a screenshot, so a hung one made each screenshot take 50 s instead of 0.2 s
# (2026-12-22). One slow query alone may be a busy moment.
spotlight_hung() {
  local rc
  [ "$(uname)" = Darwin ] && command -v mdls >/dev/null 2>&1 || return 1
  for _ in 1 2; do
    ( run_limited "${LT_SPOTLIGHT_TIMEOUT:-5}" mdls -name kMDItemContentType "$HOME" >/dev/null ) 2>/dev/null; rc=$?
    [ "$rc" -eq 142 ] || return 1
  done
}

# spotlight_restart — needs administrator rights: sudo when it works without a password, otherwise
# the macOS password dialog. launchd starts both services again; the index stays.
# The dialog's prompt text is German on purpose: the people it appears for read German (ADR-005).
spotlight_restart() {
  local cmd='killall mds; killall mds_stores; true'
  sudo -n sh -c "$cmd" >/dev/null 2>&1 && return 0
  ( run_limited 120 osascript -e "do shell script \"$cmd\" with prompt \"Spotlight hängt und wird neu gestartet.\" with administrator privileges" >/dev/null ) 2>/dev/null
}
