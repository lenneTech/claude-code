---
name: cleaning-up-disk-space
description: 'Finds and frees disk space on a developer Mac through deterministic scripts: a read-only audit lists reclaimable items (pnpm store, package caches, Docker, stale node_modules and build output, Xcode leftovers), and an executor deletes only what the user picked. Activates on "Festplatte voll", "Speicher voll", "Platz schaffen", "Speicherplatz freigeben", "was belegt meine Platte", "pnpm store ist riesig", "Docker belegt", "node_modules aufräumen", "disk full", "free up disk space". NOT for servers or deployed stages (use the TurboOps tools). NOT for dependency updates (use maintaining-npm-packages).'
---

# Cleaning Up Disk Space

Three scripts do the measuring and the deleting; Claude reads their output, the user decides,
and Claude reports. Claude does not run its own `du`, `find`, `rm` or `docker … prune` for this:
the scripts answer the same way on every run, cost about a thousand tokens instead of hundreds
of thousands, and repeat every safety check at the moment of deletion.

| Script | Does | Changes anything |
|---|---|---|
| `scripts/disk-audit.sh` | inventory: one line per finding with id, class, size, evidence | no |
| `scripts/disk-clean.sh` | deletes the ids it is given, after re-checking each | yes |
| `scripts/disk-guards.sh` | installs / reports / removes the guards | yes (LaunchAgents) |

## Workflow

### 1. Audit

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/disk-audit.sh" [--throwaway <dir>]... [--code-root <dir>]
```

Run it with a Bash timeout of 600000 ms: on a full disk it takes about three minutes, most of it
sizing photo libraries and scanning the home directory for files over 2 GB (`--no-large-files`
skips that scan). Ask before the run whether the user keeps a folder of throwaway projects (for
example `~/code/tests`); pass each one as `--throwaway`. The project root defaults to `~/code`.

Output, tab-separated, sorted by class and size:

```
# disk-audit free_mb=183681 code_root=~/code stale_days=90 regenerable_mb=21564 data_mb=5452 personal_mb=433419
# id	class	mb	note
docker-build-cache	regenerable	21180	docker builder prune -a
node-modules:~/code/acme/node_modules	regenerable	1100	project untouched 151d (since 2026-05-04)
docker-volume:crm_mongodb_data	data	361	no container uses it; may hold database data
docker-image-local:sha256:9f1c…	data	640	local image from 2026-11-05, tagged demo-db:local; no container uses it, and it may be the only copy of that build
project-dir:~/code/tests/demo	data	965	git=no-remote; last touched 2026-09-15
photos-library:~/Pictures/Photos Library.photoslibrary	personal	152714	with iCloud Photos: …
guard:pnpm-store-guard	info	0	missing; disk-guards.sh install keeps it from growing back
```

| Class | Meaning | How to present it |
|---|---|---|
| `health` | a hung system service; frees no space | fix it without asking, see below |
| `regenerable` | rebuilt or re-downloaded on demand | recommend as one block |
| `data` | may hold work or database contents | one decision per item, with the note |
| `personal` | the user's own files | advice only; the scripts never touch them |
| `info` | context | mention when it changes a decision |

**Hung Spotlight.** A `spotlight-hung` line means the service answers no metadata queries, and macOS waits for it on
every screenshot (CleanShot X, `screencapture`). Restart it right away, before the selection in step 2, because it
deletes nothing and the index stays:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/disk-clean.sh" spotlight-hung
```

Tell the user first that macOS may show a password dialog (its text is German), and never ask for the password in
the chat. Use a Bash
timeout of 200000 ms. On `failed`, pass on the command the line names.

### 2. Present and let the user choose

Show a table per class in the user's language, sizes in GB with one decimal. Say that the sum
of the `mb` column overstates the gain: pnpm imports packages as APFS clones, so `du` counts
shared blocks once per project. The executor measures the real gain with `df`.

Ask with AskUserQuestion (multi-select) which blocks or items to clean. Recommend the whole
`regenerable` class; list each `data` item separately with its note.

### 3. Execute

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/disk-clean.sh" <id> <id> ...
```

Pass the ids verbatim and quote ids that contain spaces. Each id yields one line
(`ok` / `refused` / `failed`, the id, the detail), followed by `# freed_mb=… free_mb=…`.
`--dry-run` shows what would happen without changing anything.

A `refused` line is an answer, not an obstacle: the check that refused it found the project in
use, the volume attached, the generation still referenced, or unsaved work. Report the reason;
do not work around it with a hand-written command.

`--accept-data-loss` is the only override, and it covers only `project-dir` ids whose git state
is not `safe`. Use it only after the user has seen that state for that exact folder and said yes.
For such a folder the audit also offers `node-modules-all:<dir>`, which frees most of the space
and keeps the work: offer that first.

### 4. Keep it from growing back

When the audit shows `guard:… missing`, offer the guards:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/disk-guards.sh" install   # also: status, uninstall
```

| Guard | Runs | Acts |
|---|---|---|
| `pnpm-store-guard` | daily 13:00 | prunes the pnpm store above 15 GB, at most every 14 days, never during an install |
| `mongo-log-guard` | daily 13:05 | rotates a Homebrew MongoDB log above 1 GB via `logRotate`, keeps the newest rotated file |
| `docker-image-guard` | daily 13:10, acts at most every 7 days | removes images no container uses, running or stopped, when a public registry still serves their exact digest; never a local build or an image from a private registry; skipped while Docker is off or something pulls, builds or creates |
| `disk-cleanup-guard` | hourly, **off until the user asks for it**; most starts only note the free space | removes `node_modules` of projects untouched for 90 days (14 in a linked git worktree) when an install restores them, and unused Playwright browsers. Below 80 GB free (`LT_DISK_GUARD_LOW_GB`; a higher number of GB in `~/.config/lt-dev/disk-guard-start-gb` starts them earlier), or when the disk is on course to get there within a day, also the npm/yarn/bun cache, Docker build cache, unused registry images and Xcode derived data |

`disk-cleanup-guard` deletes without asking, so a plain `install` never turns it on. Offer it separately: after the
plain `install`, run `bash ~/.local/share/lt-dev/guards/disk-cleanup-guard.sh --dry-run` in the background (some minutes with many projects), show the
list, and only on the user's yes run `disk-guards.sh install disk-cleanup-guard`. It takes only what a command brings
back unchanged. Docker volumes, build output, simulators, device support, stopped containers, local images, project
folders and personal files are never its business; the audit lists them, and the user decides.

The guard scripts are copied to `~/.local/share/lt-dev/guards`, so a plugin update cannot break
the LaunchAgents; run `install` again after an update to refresh them. While a guard runs, `install` stops without
changing anything; run it again afterwards. macOS only.

### 5. Read what the runs taught

`disk-cleanup-guard` records every run (time, items, gain by `df`) and adapts to it. Read the summary whenever disk
space comes up and the guard is on; it takes seconds and deletes nothing:

```bash
bash ~/.local/share/lt-dev/guards/disk-cleanup-guard.sh --report
```

| Learned | Effect |
|---|---|
| space gained per minute | the most productive step runs first |
| runs that gain under 200 MB | the step pauses twice as long each time, 14 days at most, one day below 40 GB free; one good run resets it. A run during which others wrote more than it freed counts as `unclear` and changes nothing |
| a folder the executor refused | is read again after 2, 4, 8, then 14 days |
| folders found but not reached in time | the next start goes on there without a new search, for a day; every check runs again before each deletion |
| free space per hour | fast growth starts the low-space steps before space is low |
| Docker busy or not answering | next try an hour later, at most six a day that remove nothing |

**Learning never widens what gets deleted.** The kinds are fixed in the code, and every check runs fresh before each
deletion, whatever the history says. When the report shows growth the guard may not touch (`disk-audit.sh --only temp`
lists temporary folders), show the user the numbers and let them decide; a new kind to delete is a code change they
approve, never a setting.

The guard waits, two days at most, while the load exceeds four times the CPU cores and less than 10 % of the CPU is
idle, unless space is nearly gone. The user
excludes folders in `~/.config/lt-dev/node-modules-keep`, one per line, with everything below them;
`--report` names entries that match no folder.

## Ids the executor accepts

| Id | Action | Re-checked before acting |
|---|---|---|
| `pnpm-store:vN` | `pnpm store prune` | is the active generation; no pnpm install running |
| `pnpm-store-old:vN` | remove the generation | older than the active one; no `links/` (global virtual store) |
| `npm-cache`, `yarn-cache`, `bun-cache` | clear the cache | `_npx` / yarn / bun not in use |
| `docker-build-cache` | `docker builder prune -a`, stopped as soon as a build starts | nothing pulls, builds or creates right now |
| `docker-images` | `docker image rm` of every image from a public registry that no container uses, never forced; takes minutes with many images | the registry still serves the exact digest; nothing pulls, builds or creates right now; local builds and private images stay |
| `docker-image-local:<image id>` | `docker image rm` of one local build, loaded image or image from a private registry | still unused by any container; not from a public registry |
| `docker-container:<name>` | `docker rm` | still stopped |
| `docker-volume:<name>`, `docker-volumes-anonymous` | `docker volume rm` | still attached to no container |
| `node-modules:<path>` | remove | a `node_modules` dir below the code root; project not in use; git tracks nothing in it |
| `node-modules-all:<dir>` | remove every `node_modules` inside | not in use |
| `build-output:<path>` | remove `.nuxt` / `.output` / `dist` / `coverage` / `.turbo` / `.next` | inside a project; not in use; git tracks nothing in it |
| `project-dir:<dir>` | remove the folder | not top-level; not in use; git `safe` or `no-git` (else `--accept-data-loss`) |
| `playwright-browser:<name>` | remove the browser | no installed Playwright references the revision |
| `jetbrains-old:<path>` | remove the old version dir | a newer version exists; the IDE is not running |
| `junk-file:<path>` | remove | `.hprof`, `.iso` or `.dmg` below `$HOME`; not open |
| `temp-dir:<path>` | none, report only | the session or person who made the folder decides |
| `spotlight-hung` | restart Spotlight (`mds`, `mds_stores`) with administrator rights | two metadata queries in a row still get no answer |
| `mongo-log` | `logRotate`, delete rotated files | mongod reachable; file not open |
| `xcode-derived-data`, `xcode-device-support`, `xcode-simulators-unavailable` | empty / `simctl delete unavailable` | Xcode not running |

"In use" means a running process names a path inside the project or has its working directory
there — that is how dev servers of parallel sessions are protected.

With `--unattended` (what `disk-cleanup-guard` passes) the executor accepts only `node-modules`, `playwright-browser`,
the package caches, `docker-build-cache`, `docker-images` and `xcode-derived-data`. A `node_modules` must then also
have a lockfile, no file edited after its install, and a project nobody has touched since the audit.

## Rules and their reasons

- **The scripts act, Claude does not.** Hand-written cleanup failed three times in the session
  these scripts were built from (2026-10-02): a zsh loop variable named `path` overwrote `PATH`,
  `[ "$a" \< "$b" ]` is not valid in zsh, and a test folder described as "from January" held a
  repository last committed in September with no remote. Each is now a check in the scripts.
- **Measure with `df`, never with `du`.** APFS clones make `du` count shared blocks repeatedly:
  emptying a 30 GB pnpm store freed 23 GB.
- **A pnpm prune empties the whole store on APFS.** pnpm imports by clone, so every store file
  has link count 1, which is exactly what `pnpm store prune` deletes. Existing `node_modules`
  keep working; every project downloads again on its next install. Treat it as a reset, not as
  routine maintenance — that is why the guard uses a size threshold.
- **A RepoDigest does not mean "pulled".** Under the containerd image store, Docker Desktop's
  default, a local build carries one too: all 15 images on one Mac had exactly one, a
  `docker compose build` among them (2026-11-07). The origin is in `docker image inspect`
  → `Identity` (`Pull` or `Build`), and that is what the image guard reads. A stopped container
  keeps its image, so remove stale containers first (`docker-container:` ids) when images
  should go.
- **A build-cache prune gives way to builds.** BuildKit holds its lock for the whole prune, and a
  build started meanwhile waits for it. On a Mac with full swap a prune ran 79 minutes and a
  parallel session's build failed after an hour with `spawnSync docker ETIMEDOUT` (2026-11-25).
  The executor therefore starts no prune next to a build and stops a running one as soon as a
  build appears; what it pruned until then stays freed. Such a `refused` line means: run the id
  again once the build is done.
- **Local builds are decided one by one, never by the guard.** Measured 2026-11-07 after about 50
  builds in a week: one local build image on the machine, in use, and no untagged ones, because
  every rebuild had replaced its predecessor. An unattended removal would gain close to nothing
  and could delete a build nobody can reproduce, so the audit lists each unused local image as
  `data` and `docker-images` leaves them alone.
- **Nothing goes unasked unless a command restores it unchanged** (Kai, 2026-12-25). The first draft of the unattended
  guard also deleted anonymous Docker volumes by age, a `dist/` that could be committed, and hand-patched
  `node_modules`. Age proves nothing about content, so these need the user's pick.
- **A pulled image is restorable only when its registry says so.** Company registries (GitLab, Harbor) expire tags by
  their own rules and need a login, and a tag can point to another build by now. The guard removed 13 images from
  private registries (2026-12-09 and 12-17) without asking; the tags still existed, but nothing had checked. So private images are
  `docker-image-local` lines, and a public one goes only after its registry confirmed the digest.
  Offline, nothing goes.
- **An unattended run measures nothing it does not need.** Sizes only inform a reader. On 2026-12-25 a run spent 88
  minutes on `du` at load 200, which it made worse, and was stopped before it deleted anything; without sizes the same
  search and all checks took under 5 minutes.
- **Data first gets a decision.** An unused Docker volume can be a project's only copy of its
  database. Volumes of containers removed in the same run become unused only afterwards and do
  not appear in that run's audit; they show up in the next one, as `data`.
- **Personal files get advice, not actions**: optimise the photo library through iCloud, archive
  video, `ollama rm` unused models, shut a VM down instead of suspending it.

## Why stores and caches grow back

| Cause | Effect | Fix |
|---|---|---|
| `pnpm install --force` | installs native binaries for all 19 platforms; ~60 % of a 30 GB store were foreign-platform binaries (2026-10-02) | do not use `--force` for a clean reinstall; delete lockfile and `node_modules` instead |
| `supportedArchitectures` in `pnpm-workspace.yaml` | adds every listed platform to store and `node_modules` | list only platforms built on this machine |
| projects pinned to an older pnpm major | keep a second store generation (`v10` next to `v11`) alive | move them to the current pnpm |
| `pnpm store prune` / `npm cache clean --force` inside a project script | empties the cache of every other project and races parallel installs | keep project scripts project-scoped |
| test suites against a local MongoDB | connection logging fills `mongo.log` (15 GB in nine months) | `mongo-log-guard` |
| compose stacks, CI reproductions and test suites | pull images nothing removes: 9 images (6.3 GB) were back a day after a cleanup (2026-11-03) | `docker-image-guard` |
| sessions and test suites working in `/private/tmp` and `$TMPDIR` | 25 GB in a day, 17 GB of test leftovers (2026-12-25) | each run cleans up one folder of its own; `disk-audit.sh --only temp` shows the rest |
| probe and test builds, throwaway stacks | stay behind as images, build cache and anonymous volumes | the cleanup rule in `managing-dev-servers` |

Registry images that must stay although no container uses them (an offline rollback, for example) go into
`~/.config/lt-dev/docker-image-keep`, one reference prefix per line; both image guards and the `docker-images` id
honour it.

## When a guard does nothing

`disk-guards.sh status` shows each guard's last log line; read it before anything else. A Node upgrade that did not
carry the global packages over left `pnpm-store-guard` without a pnpm for 13 days (2026-12-12 to 12-24), and it
logged that as "nothing to do". It now also looks in the Homebrew and pnpm directories, logs a `WARNING` when it finds
none, and prunes a store generation newer than the pnpm on `PATH` with a matching pnpm from the Corepack cache.

## Related Skills

- `maintaining-npm-packages` — dependency updates and audits, not disk space
- `managing-dev-servers` — stopping dev servers; a running server keeps its project "in use"
- `coordinating-peer-sessions` — other sessions' installs and servers are what the in-use checks protect
- `deploying-to-turboops` — disk space on servers and stages, via the TurboOps tools
