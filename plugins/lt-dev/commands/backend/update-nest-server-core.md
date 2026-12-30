---
description: Sync the vendored @lenne.tech/nest-server core from upstream into a project that keeps the framework in src/core/
argument-hint: "[--dry-run] [--target X.Y.Z] [--ref <git-sha-or-branch>] [--force]"
allowed-tools: Agent, Bash(rm -rf /tmp/nest-server-*)
disable-model-invocation: true
---

# Sync Vendored nest-server core from Upstream

Fully automated one-way sync from `github.com/lenneTech/nest-server` into a
project's vendored core at `projects/api/src/core/`. Analyzes the delta
between the vendored baseline and the chosen upstream target, detects
conflicts with local patches, categorizes each upstream hunk, reapplies the
flatten-fix pattern, and either adopts approved changes or prepares a
human-review document.

**Only for projects that have vendored the nest-server core.** For classic
npm-based nest-server updates, use `/lt-dev:backend:update-nest-server`.

## Usage

```
/lt-dev:backend:update-nest-server-core [options]
```

## Options

| Option                       | Description                                                   |
| ---------------------------- | ------------------------------------------------------------- |
| `--dry-run`                  | Analysis only — report what would change, no file modifications |
| `--target X.Y.Z`             | Sync to a specific upstream version (default: latest tag)     |
| `--ref <sha-or-branch>`      | Sync to a specific upstream commit or branch                  |
| `--force`                    | Skip conflict prompts (CI-only, dangerous)                    |
| `--no-maintain`              | Skip the full `/lt-dev:maintenance:maintain` pass — only raise packages to the upstream baseline |

## Examples

```bash
# Sync to latest upstream tag (default)
/lt-dev:backend:update-nest-server-core

# See what would change without modifying anything
/lt-dev:backend:update-nest-server-core --dry-run

# Sync to a specific version
/lt-dev:backend:update-nest-server-core --target 11.26.0

# Sync to upstream main branch (for preview)
/lt-dev:backend:update-nest-server-core --ref main
```

## What This Command Does

1. **Verify vendored state** — confirm `src/core/VENDOR.md` exists and
   `@lenne.tech/nest-server` is **not** in package.json
2. **Fetch upstream baseline and target** — clone both into a run directory of
   the agent's own under `/tmp` at the recorded baseline SHA and the chosen
   target ref; the agent removes it when the sync ends
3. **Generate diffs** — upstream delta, local changes, and the intersection
4. **Categorize hunks** — clean pick / conflict / not applicable
5. **Present curation proposal** — structured review document for human approval
6. **Apply approved changes** — patch files, reapply flatten-fix, re-run
   idempotent edge-case fixes
7. **Sync npm dependencies** — raise the project's packages to **at least** the
   versions the upstream target declares, add any new runtime helpers, then
   (unless `--no-maintain`) refresh the rest via `/lt-dev:maintenance:maintain`
8. **Validate** — tsc / lint / format / migrate:list / e2e tests, looped
   with auto-fix up to 10 times
9. **Update VENDOR.md** — new baseline, new sync history entry
10. **Commit in a structured series** — one commit per logical step

## Related Elements

| Element                                    | Purpose                                          |
| ------------------------------------------ | ------------------------------------------------ |
| **Skill**: `nest-server-core-vendoring`    | Knowledge base, flatten patterns, workflows      |
| **Agent**: `lt-dev:nest-server-core-updater` | Execution engine (spawned by this command)     |
| **Command**: `/lt-dev:backend:update-nest-server` | Classic npm-based update (non-vendored)   |
| **Command**: `/lt-dev:backend:contribute-nest-server-core` | Reverse flow — port local changes upstream |

## When to Use

| Scenario                                       | Command                                                |
| ---------------------------------------------- | ------------------------------------------------------ |
| Routine sync to latest upstream                | `/lt-dev:backend:update-nest-server-core`              |
| Check upstream delta before merging            | `/lt-dev:backend:update-nest-server-core --dry-run`    |
| Sync to a specific version                     | `/lt-dev:backend:update-nest-server-core --target X`   |
| Preview upcoming unreleased changes            | `/lt-dev:backend:update-nest-server-core --ref main`   |

---

**Spawn the nest-server-core-updater agent:**

Use the Agent tool to spawn the `lt-dev:nest-server-core-updater` agent with
the following prompt:

```
Sync the vendored @lenne.tech/nest-server core in this project from upstream.

Arguments: $ARGUMENTS

Parse the arguments for:
- --dry-run: If present, only analyze and report without making changes
- --target X.Y.Z: If present, sync to this specific version
- --ref <sha-or-branch>: If present, sync to this ref
- --force: If present, skip human conflict prompts (CI-only)
- --no-maintain: If present, skip the full npm maintenance pass (only raise packages to the upstream baseline)

After adopting core changes, raise the project's npm packages to at least the
versions the upstream target (the target clone's package.json) declares,
add any missing runtime helpers, then — unless --no-maintain or --dry-run —
run a full dependency refresh via /lt-dev:maintenance:maintain before validating.

Execute the sync workflow according to the detected mode.
Work fully autonomously but always stop for human review at the conflict
resolution stage unless --force is set.

Remember the flatten-fix edge cases: index.ts, core.module.ts, test/test.helper.ts,
common/interfaces/core-persistence-model.interface.ts.

If the project is NOT vendored (no VENDOR.md), abort immediately and tell
the user to use /lt-dev:backend:update-nest-server instead.
```

**Pause:** the agent ends its turn with the curation proposal and its question. Show both to the user and pass the
answer to the same agent through `SendMessage`, so it resumes with what it already worked out.

**Cleanup:** the agent removes its run directory before its final message. When
it pauses for review and the sync ends there (the user rejects it or does not
continue), remove the directory its pause message names, by that exact path
(`rm -rf /tmp/nest-server-sync.k3J9aQ`). Never by a pattern: a parallel session
may be syncing another project from a `/tmp/nest-server-*` folder of its own.
