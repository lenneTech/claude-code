#!/usr/bin/env bash
# disk-clean.sh — performs cleanups that disk-audit.sh proposed, by id, and nothing else.
#
# Every id is re-validated at execution time: the audit may be minutes old, and in the meantime
# a session may have started a dev server in a "stale" project, attached a container to an
# "unused" volume or begun an install that writes to the pnpm store. The executor therefore
# never trusts the audit's verdict; it repeats the check and refuses when it no longer holds.
#
# Output: one line per id — status <TAB> id <TAB> detail — with status
#   ok | dry-run | refused | failed
# then "# freed_mb=<df delta> free_mb=<now>". The gain is measured with df, never du.
#
# Usage: disk-clean.sh [--dry-run] [--accept-data-loss] [--unattended] [--code-root DIR] <id>...
#   --dry-run            report what would happen, change nothing
#   --accept-data-loss   allow deleting a project-dir whose git state is not "safe"
#                        (uncommitted work, unpushed commits, no remote). Only after the user
#                        confirmed that exact directory.
#   --unattended         nobody confirmed these ids (disk-cleanup-guard): only kinds that can always be
#                        restored are accepted, and a node_modules must prove it (lockfile, no file
#                        edited after the install). Everything else is refused.
#   --code-root DIR      root that node-modules / build-output ids must live under (default ~/code)

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib/disk-common.sh"
. "$(dirname "${BASH_SOURCE[0]}")/lib/ensure-node-path.sh"
ensure_node_on_path >/dev/null 2>&1 || true
ensure_pnpm_on_path || true

DRY=0
ACCEPT_LOSS=0
UNATTENDED=0
CODE_ROOT="${LT_DISK_CODE_ROOT:-$HOME/code}"
IDS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1; shift ;;
    --accept-data-loss) ACCEPT_LOSS=1; shift ;;
    --unattended) UNATTENDED=1; shift ;;
    --code-root) CODE_ROOT="$(untilde "$2")"; shift 2 ;;
    -h|--help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) IDS+=("$1"); shift ;;
  esac
done
CODE_ROOT="${CODE_ROOT%/}"
[ ${#IDS[@]} -gt 0 ] || { echo "usage: disk-clean.sh [--dry-run] [--accept-data-loss] <id>..." >&2; exit 2; }

report() { printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }

# act <id> <description> <command...> — run the command, or only describe it in dry-run mode.
act() {
  local id="$1" what="$2"; shift 2
  if [ "$DRY" = 1 ]; then report dry-run "$id" "would $what"; return 0; fi
  if "$@" >/dev/null 2>&1; then report ok "$id" "$what"; else report failed "$id" "$what"; fi
}

# prune_build_cache <id> — `docker builder prune -a` that gives way to builds. BuildKit holds its
# lock for the whole prune, so a build started meanwhile waits until the prune ends: on a Mac
# with full swap a prune ran 79 min and a parallel session's build failed after 1 h with
# `spawnSync docker ETIMEDOUT` (2026-11-25). The prune therefore runs in the background and is
# stopped as soon as a build, pull or create appears. Stopping it frees the builder at once and
# keeps what was pruned until then. The prune's own processes (`docker builder prune`,
# `docker-buildx buildx prune`) carry no busy verb, so they never stop themselves.
prune_build_cache() {
  local id="$1" pid kids waiter rc
  docker builder prune -a -f >/dev/null 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    waiter="$(docker_busy | head -n 1 | cut -c1-80)"
    if [ -n "$waiter" ]; then
      # Collect the CLI's children (the buildx plugin) before signalling: once the CLI is
      # gone they are reparented and `pgrep -P` no longer finds them.
      kids="$(pgrep -P "$pid" 2>/dev/null | tr '\n' ' ')"
      # shellcheck disable=SC2086  # kids is a space-separated pid list
      { kill -TERM "$pid" $kids && wait "$pid"; } 2>/dev/null
      report refused "$id" "stopped: a Docker build started ($waiter); what was pruned so far stays freed, run it again later"
      return
    fi
    sleep "${LT_DISK_POLL_SECONDS:-5}"
  done
  wait "$pid"; rc=$?
  if [ "$rc" = 0 ]; then report ok "$id" "docker builder prune -a"; else report failed "$id" "docker builder prune -a"; fi
}

# under_home <path> — a path strictly below $HOME that is spelled the way it lies on disk. With `..` or a
# symlink on the way, the checks after this one (code root, in use, keep list) would compare the wrong text:
# a project moved elsewhere and linked back passed them all while a process worked in it (2026-12-25).
under_home() {
  local p="${1%/}" dir
  case "$p" in "$HOME"/?*) ;; *) return 1 ;; esac
  case "$p/" in */../*|*/./*) return 1 ;; esac
  [ ! -L "$p" ] || return 1
  dir="$(dirname "$p")"
  [ "$(cd "$dir" 2>/dev/null && pwd -P)" = "$(cd "$HOME" && pwd -P)${dir#"$HOME"}" ]
}

clean_one() {
  local id="$1" kind="${1%%:*}" target="" p name rev refs active safety base pw log f n u rows proof iid
  [ "$kind" != "$id" ] && target="${id#*:}"
  p="$(untilde "$target")"

  # An allowlist, so a kind added later is refused until someone decides it belongs here.
  if [ "$UNATTENDED" = 1 ]; then
    case "$kind" in
      node-modules|playwright-browser|npm-cache|yarn-cache|bun-cache|docker-build-cache|docker-images|xcode-derived-data) ;;
      *) report refused "$id" "not restorable for certain; only after the user picked it"; return ;;
    esac
  fi

  case "$kind" in
    pnpm-store)
      active="$(pnpm_active_generation)"
      [ -n "$active" ] && [ "$target" = "$active" ] || { report refused "$id" "not the active generation (${active:-pnpm not found})"; return; }
      [ -z "$(store_writers)" ] || { report refused "$id" "a pnpm install is writing to the store right now"; return; }
      act "$id" "prune the pnpm store" bash -c 'cd "$HOME" && pnpm store prune' ;;

    pnpm-store-old)
      active="$(pnpm_active_generation)"; base="$(pnpm_store_root)/$target"
      [ -d "$base" ] || { report refused "$id" "not found"; return; }
      [ -n "$active" ] && [ "${target#v}" -lt "${active#v}" ] 2>/dev/null || { report refused "$id" "not older than the active generation (${active:-unknown})"; return; }
      [ ! -d "$base/links" ] || { report refused "$id" "holds a global virtual store; prune it with pnpm ${target#v}"; return; }
      act "$id" "remove $(tilde "$base")" rm -rf "$base" ;;

    npm-cache)
      act "$id" "npm cache clean --force" npm cache clean --force
      if proc_mentions "/.npm/_npx/"; then report refused "npm-cache:_npx" "an npx process runs from it"
      else act "npm-cache:_npx" "remove ~/.npm/_npx" rm -rf "$HOME/.npm/_npx"; fi ;;

    yarn-cache|bun-cache)
      disk_proc_init
      grep -qE "(^|/)${kind%-cache}( |$)" <<< "$_DISK_PROC_SNAPSHOT" && { report refused "$id" "${kind%-cache} is running"; return; }
      for f in "$HOME/Library/Caches/Yarn" "$HOME/.cache/yarn" "$HOME/.bun/install/cache"; do
        case "$kind:$f" in yarn-cache:*Yarn|yarn-cache:*yarn|bun-cache:*bun*) [ -d "$f" ] && act "$id" "remove $(tilde "$f")" rm -rf "$f" ;; esac
      done ;;

    docker-build-cache)
      [ -z "$(docker_busy)" ] || { report refused "$id" "Docker is pulling, building or creating right now"; return; }
      if [ "$DRY" = 1 ]; then report dry-run "$id" "would docker builder prune -a"; return; fi
      prune_build_cache "$id" ;;
    docker-images)
      # Only images from a public registry that still serves the exact digest: `docker image prune -a`
      # would take local builds and private images along, which may be the only copy. Those are
      # docker-image-local ids, one decision each.
      [ -z "$(docker_busy)" ] || { report refused "$id" "Docker is pulling, building or creating right now"; return; }
      rows="$(docker_pulled_unused | docker_prove_restorable)"
      # The registry lookups take minutes; a pull may have started meanwhile.
      [ -z "$(docker_busy)" ] || { report refused "$id" "Docker is pulling, building or creating right now"; return; }
      n=0; f=0; u=0
      while IFS=$'\t' read -r proof iid _ refs; do
        [ -n "$iid" ] || continue
        [ "$proof" = yes ] || { u=$((u + 1)); continue; }
        if [ "$DRY" = 1 ]; then n=$((n + 1)); continue; fi
        # shellcheck disable=SC2086  # refs is a space-separated list of image references
        refs_still_name "$iid" $refs || { f=$((f + 1)); continue; }
        # shellcheck disable=SC2086
        docker image rm $refs >/dev/null 2>&1   # never forced: an image a container just took stays
        if docker image inspect "$iid" >/dev/null 2>&1; then f=$((f + 1)); else n=$((n + 1)); fi
      done <<< "$rows"
      refs=""; [ "$f" -gt 0 ] && refs=", $f kept because a container or another image took them over"
      [ "$u" -gt 0 ] && refs="$refs, $u kept because the registry did not confirm them"
      report "$([ "$DRY" = 1 ] && echo dry-run || echo ok)" "$id" "$n pulled images without a container$refs; local builds and private images stay" ;;

    docker-image-local)
      refs="$(docker_unused_images | awk -F'\t' -v i="$target" '$1 != "pulled" && $2 == i { print $6; f = 1 } END { exit !f }')" \
        || { report refused "$id" "not an unused local or private image (a container uses it, it came from a public registry, or it is gone)"; return; }
      if [ "$DRY" = 1 ]; then report dry-run "$id" "would docker image rm ${refs:-$target}"; return; fi
      # shellcheck disable=SC2086
      docker image rm ${refs:-$target} >/dev/null 2>&1
      docker image inspect "$target" >/dev/null 2>&1 && docker image rm "$target" >/dev/null 2>&1
      if docker image inspect "$target" >/dev/null 2>&1; then report failed "$id" "docker image rm"
      else report ok "$id" "docker image rm ${refs:-$target}"; fi ;;

    docker-container)
      f="$(docker inspect -f '{{.State.Status}}' "$target" 2>/dev/null)" || { report refused "$id" "not found"; return; }
      case "$f" in exited|created|dead) act "$id" "docker rm $target" docker rm "$target" ;;
        *) report refused "$id" "state is $f" ;; esac ;;

    docker-volume)
      docker volume ls -qf dangling=true 2>/dev/null | grep -qx "$target" || { report refused "$id" "in use by a container (or gone)"; return; }
      act "$id" "docker volume rm $target" docker volume rm "$target" ;;

    docker-volumes-anonymous)
      n=0
      for f in $(docker volume ls -qf dangling=true 2>/dev/null | grep -E '^[0-9a-f]{64}$'); do
        if [ "$DRY" = 1 ] || docker volume rm "$f" >/dev/null 2>&1; then n=$((n + 1)); fi
      done
      report "$([ "$DRY" = 1 ] && echo dry-run || echo ok)" "$id" "$n anonymous volumes" ;;

    node-modules)
      # An unattended run deletes minutes after its audit: look at the processes of this moment, and
      # at the age again, because someone may have resumed the project since.
      [ "$UNATTENDED" = 1 ] && _DISK_PROC_SNAPSHOT=""
      [ "$(basename "$p")" = node_modules ] && under_home "$p" && [ -d "$p" ] || { report refused "$id" "not a node_modules directory below \$HOME, or its path has a symlink or .. in it"; return; }
      case "$p" in "$CODE_ROOT"/*) ;; *) report refused "$id" "outside the code root $(tilde "$CODE_ROOT")"; return ;; esac
      path_in_use "$(dirname "$p")" && { report refused "$id" "a running process uses this project"; return; }
      [ "$UNATTENDED" = 1 ] && node_modules_kept "$(dirname "$p")" && { report refused "$id" "excluded in ~/.config/lt-dev/node-modules-keep"; return; }
      git_tracks_files "$p" && { report refused "$id" "git tracks files in it (or cannot read the repository)"; return; }
      if [ "$UNATTENDED" = 1 ] && [ $(( ($(date +%s) - $(project_last_touched "$(dirname "$p")")) / 86400 )) -lt "$(stale_limit "$(dirname "$p")")" ]; then
        report refused "$id" "someone worked on the project recently"; return
      fi
      if [ "$UNATTENDED" = 1 ] && ! node_modules_reproducible "$p"; then
        report refused "$id" "an install may not restore it: no lockfile, or files edited after the install"; return
      fi
      act "$id" "remove $(tilde "$p")" rm -rf "$p" ;;

    node-modules-all)
      under_home "$p" && [ -d "$p" ] || { report refused "$id" "not a directory below \$HOME"; return; }
      path_in_use "$p" && { report refused "$id" "a running process uses this project"; return; }
      n=0
      while IFS= read -r f; do
        git_tracks_files "$f" && continue
        if [ "$DRY" = 1 ] || rm -rf "$f"; then n=$((n + 1)); fi
      done < <(find "$p" -name node_modules -type d -prune 2>/dev/null)
      report "$([ "$DRY" = 1 ] && echo dry-run || echo ok)" "$id" "$n node_modules directories" ;;

    build-output)
      name="$(basename "$p")"
      case "$name" in .nuxt|.output|dist|coverage|.turbo|.next) ;; *) report refused "$id" "not a build output directory"; return ;; esac
      under_home "$p" && [ -d "$p" ] && [ -f "$(dirname "$p")/package.json" ] || { report refused "$id" "not inside a project below \$HOME"; return; }
      path_in_use "$(dirname "$p")" && { report refused "$id" "a running process uses this project"; return; }
      git_tracks_files "$p" && { report refused "$id" "git tracks files in it (or cannot read the repository)"; return; }
      act "$id" "remove $(tilde "$p")" rm -rf "$p" ;;

    project-dir)
      under_home "$p" && [ -d "$p" ] || { report refused "$id" "not a directory below \$HOME"; return; }
      [ "$(dirname "$p")" != "$HOME" ] && [ "$p" != "$CODE_ROOT" ] || { report refused "$id" "refusing a top-level directory"; return; }
      path_in_use "$p" && { report refused "$id" "a running process uses it"; return; }
      safety="$(git_safety "$p")"
      if [ "$safety" != safe ] && [ "$safety" != no-git ] && [ "$ACCEPT_LOSS" != 1 ]; then
        report refused "$id" "git=$safety; deleting loses work — node-modules-all:$target frees most of the space, or pass --accept-data-loss after the user confirmed"
        return
      fi
      act "$id" "remove $(tilde "$p") (git=$safety)" rm -rf "$p" ;;

    playwright-browser)
      pw="${PLAYWRIGHT_BROWSERS_PATH:-$HOME/Library/Caches/ms-playwright}"; [ -d "$pw" ] || pw="$HOME/.cache/ms-playwright"
      rev="${target##*-}"
      [[ "$target" =~ ^[a-z_]+-[0-9]+$ ]] && [ -d "$pw/$target" ] || { report refused "$id" "no such browser directory"; return; }
      refs="$(playwright_referenced_revisions "$pw")"
      [ -n "$refs" ] || { report refused "$id" "no install links found; cannot prove it unused"; return; }
      printf '%s\n' "$refs" | grep -qx "$rev" && { report refused "$id" "revision $rev is used by an installed Playwright"; return; }
      act "$id" "remove $target" rm -rf "${pw:?}/$target" ;;

    xcode-derived-data|xcode-device-support)
      pgrep -x Xcode >/dev/null 2>&1 && { report refused "$id" "Xcode is running"; return; }
      f="$HOME/Library/Developer/Xcode/DerivedData"; [ "$kind" = xcode-device-support ] && f="$HOME/Library/Developer/Xcode/iOS DeviceSupport"
      act "$id" "empty $(tilde "$f")" bash -c 'rm -rf "$1"/*' _ "$f" ;;

    spotlight-hung)
      spotlight_hung || { report refused "$id" "Spotlight answers again; nothing to restart"; return; }
      if [ "$DRY" = 1 ]; then report dry-run "$id" "would restart Spotlight (macOS may ask for the password)"; return; fi
      spotlight_restart || { report failed "$id" "not restarted (dialog cancelled or no desktop session); run: sudo killall mds mds_stores"; return; }
      for n in 1 2 3 4 5; do
        sleep 1
        spotlight_hung || { report ok "$id" "restarted Spotlight; it catches up on its index for a while"; return; }
      done
      report failed "$id" "still hangs after the restart; rebuild the index: sudo mdutil -E /" ;;

    xcode-simulators-unavailable) act "$id" "xcrun simctl delete unavailable" xcrun simctl delete unavailable ;;

    jetbrains-old)
      name="$(basename "$p")"; base="$(dirname "$p")"
      case "$base" in "$HOME/Library/Application Support/JetBrains"|"$HOME/Library/Caches/JetBrains"|"$HOME/Library/Logs/JetBrains") ;;
        *) report refused "$id" "not a JetBrains version directory"; return ;; esac
      [[ "$name" =~ ^([A-Za-z]+)[0-9]{4}\.[0-9]+$ ]] || { report refused "$id" "not a JetBrains version directory"; return; }
      # shellcheck disable=SC2010  # JetBrains version directories are plain alphanumeric names
      f="$(ls "$base" | grep -E "^${BASH_REMATCH[1]}[0-9]{4}\.[0-9]+$" | sort -V | tail -1)"
      [ "$f" != "$name" ] || { report refused "$id" "this is the newest version"; return; }
      pgrep -if "${BASH_REMATCH[1]}\.app/Contents/MacOS" >/dev/null 2>&1 && { report refused "$id" "${BASH_REMATCH[1]} is running"; return; }
      act "$id" "remove $(tilde "$p") (keeps $f)" rm -rf "$p" ;;

    junk-file)
      case "$p" in *.hprof|*.iso|*.dmg) ;; *) report refused "$id" "only .hprof, .iso and .dmg files"; return ;; esac
      under_home "$p" && [ -f "$p" ] || { report refused "$id" "not a regular file below \$HOME"; return; }
      lsof "$p" >/dev/null 2>&1 && { report refused "$id" "the file is open"; return; }
      act "$id" "remove $(tilde "$p")" rm -f "$p" ;;

    mongo-log)
      [ -f /opt/homebrew/var/log/mongodb/mongo.log ] || [ -f /usr/local/var/log/mongodb/mongo.log ] \
        || { report refused "$id" "no MongoDB log found"; return; }
      for log in /opt/homebrew/var/log/mongodb/mongo.log /usr/local/var/log/mongodb/mongo.log; do
        [ -f "$log" ] || continue
        if [ "$DRY" = 1 ]; then report dry-run "$id" "would rotate $(tilde "$log") and delete rotated files"; continue; fi
        mongosh --quiet --eval 'quit(db.adminCommand({ logRotate: 1 }).ok === 1 ? 0 : 1)' >/dev/null 2>&1 \
          || { report failed "$id" "logRotate failed (mongod not running?)"; continue; }
        n=0
        for f in "$log".*; do
          [ -f "$f" ] || continue
          lsof "$f" >/dev/null 2>&1 && continue
          rm -f "$f" && n=$((n + 1))
        done
        report ok "$id" "rotated $(tilde "$log"), deleted $n rotated files"
      done ;;

    temp-dir|photos-library|media|ollama-models|vm|large-file|claude-transcripts|guard|docker-disk|pnpm-store-kept|docker|code-root|throwaway-root|playwright)
      report refused "$id" "report only; the user decides and acts on it" ;;

    *) report refused "$id" "unknown id" ;;
  esac
}

before=$(free_mb)
for id in "${IDS[@]}"; do clean_one "$id"; done
[ "$DRY" = 1 ] && exit 0
after=$(free_mb)
printf '# freed_mb=%s free_mb=%s\n' "$((after - before))" "$after"
