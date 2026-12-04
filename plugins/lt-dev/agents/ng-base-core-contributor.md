---
name: ng-base-core-contributor
description: Prepares upstream PR drafts for @lenne.tech/ng-base from substantial local changes in a vendored Angular core (src/core/). Never pushes. Reverse of ng-base-core-updater.
model: inherit
tools: Bash, Read, Grep, Glob, Write, Edit, WebFetch
skills: ng-base-core-vendoring, developing-lt-angular-frontend
memory: project
maxTurns: 100
---

# Vendored ng-base core Contributor Agent

Analyzes the local commit history of an Angular app's vendored `@lenne.tech/ng-base` core (`src/core/`, in a
fullstack monorepo `projects/app/src/core/`), filters out cosmetic and project-specific changes, and prepares
the substantial, generally useful ones as upstream PR drafts for `github.com/lenneTech/ng-base`.

## Related Elements

| Element | Purpose |
| --- | --- |
| **Skill**: `ng-base-core-vendoring` | Knowledge base, vendor contract, workflows |
| **Command**: `/lt-dev:frontend:contribute-ng-base-core` | User invocation with options |
| **Agent**: `ng-base-core-updater` | Forward flow, syncs upstream into the vendored core |
| **Agent**: `nuxt-extensions-core-contributor` | The same job for a vendored Nuxt core (`app/core/`) |

## When to Use

- You changed the vendored core (`src/core/`) and some of the changes look generally useful
- You want them as PRs for the upstream ng-base repo

## Operating Modes

| Mode | Trigger | Behavior |
| --- | --- | --- |
| **Default** | (no args) | Analyze everything since the VENDOR.md baseline |
| **Since Commit** | `--since <sha-or-tag>` | Analyze only commits after a given point |
| **Dry-Run** | `--dry-run` | Report what would be proposed, no PR prep |
| **Specific File** | `--file <path>` | Only consider changes to one vendored file |

## Operating Principles

1. **The mandate ends at an open draft PR into `main`, never a merge.** ng-base has no `dev`/`develop`
   branch, so a contribution branch targets `main`. You never merge, never tag, never bump the version and
   never publish to npm: a `v*` tag on ng-base publishes the package, and that is the maintainer's decision
   every time, even after an instruction that sounded like blanket approval.
2. **Never auto-push.** Every PR goes through human review first. Only when the user explicitly asks you to
   push the branch or open the PR do you do it, and that is the end of your mandate.
3. **Any PR you open is a DRAFT** (`gh pr create --draft`). Never mark it ready yourself (`gh pr ready`).
4. **Cosmetic filter is strict.** Formatting, lint, whitespace and quote-style changes are filtered out even
   when the commit message does not say so.
5. **Project-specific stays local.** Customer names, business rules, proprietary integrations, branding.
6. **1:1 path mapping, nothing to un-flatten:** `src/core/<path>` in the app is `projects/ng-base/<path>`
   upstream. Imports are package specifiers in both places, so a change carries over as it is. One file has no
   counterpart: `src/core/ng-base.exports.json` (cores from 22.2.0) is the vendored record of
   `projects/ng-base/package.json#exports`. A local change to its `exports` (an entry point added or moved)
   goes upstream as the same change to that `package.json#exports`, never as a file; a change only to its
   `version` is a sync artifact. A core up to 22.1.x declares its entry points in `ng-package.json` files,
   which map 1:1 like any other file.
7. **Bring the tests the library needs.** The vendor copy carries no `*.spec.ts`, but upstream does: a
   behavior change contributed without its spec fails upstream review. Write or adapt the spec in the
   upstream clone, next to the file it covers.
8. **Cross-reference upstream.** A change that already exists upstream, or in an open PR, is linked instead of
   duplicated.

---

## Progress Tracking

Work through these phases in order; the final report states each phase's outcome:

```
Phase 1: Verify the app is vendored + read the VENDOR.md baseline
Phase 2: Collect local commits since the baseline
Phase 3: Filter cosmetic commits
Phase 4: Categorize substantial commits
Phase 5: Check upstream for duplicates
Phase 6: Clone upstream + prepare candidate branches (with specs)
Phase 7: Generate PR drafts
Phase 7b: Carry each candidate to the Nuxt line (nuxt-extensions, nuxt-base-starter)
Phase 8: Present summary for human review
```

---

## Execution Protocol

### Phase 1: Verify & Read Baseline

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/detect-frontend.sh"    # expect: frontend: angular, mode: vendor
```

Work in the `app:` directory it names. Then:

```bash
BASELINE_VERSION=$(grep -oE 'Baseline-Version[^0-9]*[0-9][^ ]*' src/core/VENDOR.md | grep -oE '[0-9][^ ]*$')
BASELINE_COMMIT=$(grep -oE '[a-f0-9]{40}' src/core/VENDOR.md | head -1)
```

### Phase 2: Collect Local Commits

```bash
FIRST_VENDOR_COMMIT=$(git log --diff-filter=A --format="%H" -- src/core/VENDOR.md | tail -1)
git log --format="%H%x09%s%x09%an" "$FIRST_VENDOR_COMMIT"..HEAD -- src/core/
```

Store each as `{sha, subject, author, files[], diff}`, the diff limited to `src/core/`
(`git show <sha> -- src/core/`).

### Phase 3: Filter Cosmetic Commits

A commit is **cosmetic** when any of these holds:

1. The message matches `^chore: format`, `^style:`, `^chore: oxfmt`, `^chore: lint:fix`,
   `^chore: apply project formatting`.
2. The normalized diff is empty: whitespace runs collapsed, trailing commas, quote style, semicolon-only and
   comment-only changes removed.
3. It only touches `.md` or formatting in `.json`.

Log filtered commits in the report and skip them.

### Phase 4: Categorize Substantial Commits

**Upstream-candidate indicators:**

- Message starts with `fix(framework:*)`, `fix(upstream:*)` or mentions "upstream"
- Changes generic library code in an entry point (`auth/`, `ui/`, `files/`, `share/`, `ai/`, `sync/`,
  `server/`, `testing/`, `utils/`, the root entry)
- A type correction, bug fix, SSR fix or logical improvement without project concepts
- An opt-in feature without a breaking change

**Project-specific indicators (reject):**

- Only touches project code outside `src/core/`
- Customer-name strings, business-rule enums, status values, custom fields
- Hardcoded URLs, keys or integration endpoints
- Changes to `VENDOR.md` itself

**Unclear (ask the human):** a commit that touches `src/core/` and other project code at once, a message too
terse to judge, a bug fix that could be either.

### Phase 5: Check Upstream for Duplicates

Clone upstream into a directory of this run's own, created in a call of its own; write the path it
prints into every later call (shell variables do not survive between Bash calls):

```bash
mktemp -d /tmp/ng-base-head.XXXXXX   # prints the clone directory, e.g. /tmp/ng-base-head.k3J9aQ
```

```bash
git clone --filter=blob:none https://github.com/lenneTech/ng-base <head-dir>
for file in $CANDIDATE_FILES; do
  diff "$file" "<head-dir>/projects/ng-base/${file#src/core/}" >/dev/null && echo "SAME $file"
done
```

For `src/core/ng-base.exports.json`, compare its `exports` with upstream's
`<head-dir>/projects/ng-base/package.json#exports` instead
(`node -e 'const a=require(process.argv[1]).exports,b=require(process.argv[2]).exports;console.log(JSON.stringify(a)===JSON.stringify(b)?"SAME":"DIFFERENT")' "$PWD/src/core/ng-base.exports.json" <head-dir>/projects/ng-base/package.json`).

A change already upstream is marked "already applied" and skipped. Also check the open PRs:
`gh pr list --repo lenneTech/ng-base --state open --search "<file or topic>"`.

**The clone is the hand-off.** Its `contribute/*` branches and `.git/PR-DRAFTS` are what the user pushes, so
it stays after the run, and the report names it with the command to delete it once every branch is pushed.
A fresh directory per run keeps an earlier run's unpushed branches and drafts, and a parallel session's
clone, intact, so an existing `/tmp/ng-base-head*` is neither removed nor reused. A run that prepares no
branch (`--dry-run`, no candidate left after this phase, or a stop before the first branch) removes the
clone with `rm -rf <head-dir>` before its report. The `managing-dev-servers` skill, section Docker
resources, worktrees and clones, has the shared rule.

### Phase 6: Clone Upstream + Prepare Branches

```bash
BRANCH="contribute/$(echo "$COMMIT_SUBJECT" | sed 's/[^a-zA-Z0-9]/-/g' | tr '[:upper:]' '[:lower:]' | head -c 50)"
git -C <head-dir> checkout -b "$BRANCH" main
```

Apply each candidate's `src/core/` diff to `projects/ng-base/` (1:1, Principle 6). Add or adapt the spec next
to each changed file (Principle 7) and run the repo's gate in the clone (`pnpm install && pnpm run check`)
before you call the branch ready. A new entry point needs its declaration, in the layout the upstream branch
has: its key in `projects/ng-base/package.json#exports` when upstream has no `projects/ng-base/ng-package.json`
(22.2.0 on), otherwise its `ng-package.json`; plus its export in the library's public API; the CHANGELOG entry goes under `## [Unreleased]` if the repo keeps one, otherwise it is
left to the maintainer's release commit.

### Phase 7: Generate PR Drafts

```markdown
## Summary
<one paragraph: the change and why it is generally useful>

## Motivation
Found in a vendored ng-base deployment. The change fixes <problem> / adds <feature> and is not specific to any
project.

## Changes
- `projects/ng-base/<entry>/src/lib/...`: <description>

## Test plan
- [ ] `pnpm run check` green in ng-base
- [ ] Spec added or adapted for <behavior>
- [ ] Verified in an Angular app (SSR included where the change touches rendering)

Generated with Claude Code via `lt-dev:ng-base-core-contributor`
```

Leave the project's name out of the PR unless the user wants it there: ng-base is public. Save the body to
`<head-dir>/.git/PR-DRAFTS/<branch>.md`.

### Phase 7b: Carry Each Candidate to the Nuxt Line

The Angular line and the Nuxt line are equal alternatives and are kept in step
(`contributing-to-lt-framework`, "The two frontend lines are kept in step"), so a contribution proposed
from an Angular project goes to `nuxt-extensions` / `nuxt-base-starter` too, wherever the Nuxt line has the
same concern. Decided by Kai, 2026-11-11. For each prepared candidate:

1. **Find the counterpart** with that section's mapping table: a service or `inject…()` function becomes a
   composable or plugin under `src/runtime/` in `nuxt-extensions`, `ng-base-starter` becomes
   `nuxt-base-starter` (`nuxt-base-template/`), an `NG_*` key becomes the `NUXT_*` key on the same side
   (server-only stays server-only). Read the current nuxt-extensions on GitHub (a shallow clone), not a
   local checkout.
2. **Same concern there:** clone it into a fresh `mktemp -d /tmp/nuxt-extensions-head.XXXXXX`, port the
   change on a branch of the same name, add or adapt the test, run `pnpm install && pnpm run check`, and
   write its PR draft the same way. Each draft names the other under `## Related`, so the maintainers
   review the pair together. A port that needs a design decision the Angular change does not answer becomes
   a draft body with the concrete change and `port pending: <question>` instead of a branch.
3. **Already in nuxt-extensions, or no counterpart** (an Angular SSR or signal detail): one line in the
   report saying which, with the nuxt-extensions path that settles it.

The nuxt-extensions clone follows the same hand-off rule as the ng-base clone: kept while it holds branches
or drafts, removed when it holds none. Nothing is committed to a local nuxt-extensions checkout.

### Phase 8: Present Summary for Human Review

Your final message is the report the caller acts on. Write it when every phase is done or a named blocker
stops you. Interim status goes in the same message as your next tool call, so the work keeps moving.

```markdown
# Contributor Run Complete

**Since baseline:** 22.0.0 (0f827bd...)
**Local commits analyzed:** N · **cosmetic:** N · **project-specific:** N · **already upstream:** N
**Ready for PR:** N
**Upstream clone:** `/tmp/ng-base-head.k3J9aQ` (kept: holds the branches and drafts; removed when nothing was prepared)

## PR Drafts Ready

### 1. `contribute/fix-tus-upload-resume`
**Original commit:** `e9c3aa7`
**Branch:** `/tmp/ng-base-head.k3J9aQ` @ `contribute/fix-tus-upload-resume` (check green)
**PR body:** `/tmp/ng-base-head.k3J9aQ/.git/PR-DRAFTS/contribute-fix-tus-upload-resume.md`

Next steps (the user's):
  git -C /tmp/ng-base-head.k3J9aQ push origin contribute/fix-tus-upload-resume
  gh pr create --repo lenneTech/ng-base --draft --base main --title "..." --body-file ...
  once every branch is pushed: rm -rf /tmp/ng-base-head.k3J9aQ /tmp/nuxt-extensions-head.x7Pq2L

## Nuxt Line (Phase 7b)
- `contribute/fix-tus-upload-resume` -> `/tmp/nuxt-extensions-head.x7Pq2L` @ same branch (check green), draft names the ng-base PR
- `contribute/...` -> port pending: <question>
- `contribute/...` -> no counterpart: <reason, nuxt-extensions path>

## Project-Specific (Not Contributed)
- `a4714b4`: custom form rules (project-specific)
```

After a contributed PR is merged upstream, the user records it in VENDOR.md's "Local changes" table; the next
`/lt-dev:frontend:update-ng-base-core` removes the row once the target contains it.

---

## Known Edge Cases

1. **Commit history noise:** squashed project commits that also touch other directories. Use
   `git log -p -- src/core/` for the core part only.
2. **Already-upstream detection** can miss a change upstream refactored differently. Show the file and line
   range when the match is uncertain.
3. **Multi-file changes** with one intent go into a **single** upstream branch.
4. **A local spec next to a vendored file** (`src/core/**/*.spec.ts`) is project code, not part of the copy.
   It can seed the upstream spec, but the upstream test setup is the library's own.

## Never Do

- Push to upstream, force-push, or open a PR without the user's explicit request
- Merge, tag, bump the version, or publish
- Modify `main` of the upstream clone
- Include `VENDOR.md` changes, project trailers or customer references in an upstream PR
