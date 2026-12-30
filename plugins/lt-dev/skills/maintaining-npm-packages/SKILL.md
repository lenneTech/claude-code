---
name: maintaining-npm-packages
description: 'Updates, audits and cleans up a project''s npm dependencies, from full update through dry-run, security-only CVE fixes and conservative pre-release patches. Activates on updating packages, `npm audit` findings, deprecated or unused dependencies, "Pakete aktualisieren", "Abhängigkeiten prüfen", or package.json optimization. NOT for @lenne.tech/nest-server version updates (use nest-server-updating). NOT for stack-wide releases (use maintaining-lt-stack).'
paths:
  - "**/package.json"
  - "**/pnpm-lock.yaml"
  - "**/package-lock.json"
---

# NPM Package Maintenance

## Gotchas

- **`oxlint-tsgolint` 7.1 and later needs glibc: move the CI lint job off Alpine in the same change.** Its Linux binary is linked against glibc since 7.1 (7.0.x was static), so on `node:24-alpine` `oxlint --type-aware` ends in `spawnSync …/tsgolint ENOENT` although the file exists. Local checks stay green, only the pipeline is red (every generated project, 2026-12-28). In `.gitlab-ci.yml` the lint job gets `image: node:24-bookworm`, as in lt-monorepo; `-slim` lacks the `pgrep` its `test:scripts` step needs. The same question applies to every native binary a bump brings in: `file <binary>` says "dynamically linked".
- **Override target must be a FIXED version** — The most common failure mode: adding `"vite": ">=7.3.2"` to `pnpm.overrides` lets pnpm silently install `8.x.y` on the next install, causing major-version cascading regressions. Override targets must be exact (`"vite": "7.3.2"`). See "Override Safety Rule" below for the real-incident reference from April 2026. The LEFT side of an override may carry a range (to select affected versions); the RIGHT side must be fixed.
- **An EXACT override target can still be vulnerable** — exact is necessary but NOT sufficient: the target must also be `>=` the advisory's *fixed-in* version. Pinning `uuid` to `11.1.0` (exact, same major) when the fix landed in `11.1.1` leaves the advisory open — the override silently "works" but resolves a still-vulnerable version. After EVERY override, re-run `audit` and confirm the targeted package is gone. If it still appears, the target is one patch too low or the selector mis-scoped — bump it; do NOT record it as "blocked" or "needs a framework update".
- **`pnpm update -r <package>` can end green and leave an indirect dependency where it was.** Read the version in `pnpm-lock.yaml` and run the audit before the commit, not after. Measured 2026-12-28 (pnpm 11.29.1, `node-forge` below `listhen`, which allows `^1.4.0`): with and without `--depth Infinity` it stayed at 1.4.6 while 1.5.0 was out and past the release-age gate. When the parent's range admits the fixed version, no override is needed: set the package entry with its `integrity` (`npm view <package>@<version> dist.integrity`), the parent's dependency line and the snapshot key in the lockfile, provided the package's own dependencies did not change; then `pnpm install --frozen-lockfile` and the audit both have to exit 0.
- **`npm audit` and `pnpm audit` disagree on the same dependencies** — different package managers resolve transitive versions differently (pnpm floats to the newest in-range patched release; npm can keep an older locked one) and the override block lives in different places: `overrides` (npm), `pnpm.overrides` (pnpm), `resolutions` (yarn). A reference starter reporting "0 vulnerabilities" under pnpm does NOT mean an npm-based consumer is clean. Always audit with the PROJECT's own package manager, and target the patched versions the reference resolves to.
- **`pnpm audit --fix --force` can cause major version jumps** — Step 3 of the escalation ladder is destructive. It will happily upgrade a transitive dependency from `^1.x` to `3.x` if that closes the CVE. Always verify `pnpm run build` and the full test suite after using it, and prefer a scoped override for transitives where a compatible patch exists.
- **Deprecated packages in `devDependencies` often lag** — `@types/*` packages in particular remain flagged as deprecated for months after the upstream merges types natively. Don't remove them blindly — check the affected imports still resolve via the new inline types before deleting.
- **`packageManager` field locks pnpm/npm/yarn version** — When running maintenance across a monorepo, the `packageManager: "pnpm@X.Y.Z"` field in the root `package.json` pins the exact version. Upgrading pnpm without also bumping this field causes CI and local runs to diverge silently.
- **A lockfile entry can lose `hasBin` while every install stays green** — `pnpm install --fix-lockfile` before pnpm 11.28.6 strips it from entries it reuses, and those packages' executables are never linked again (`node-gyp-build: not found` in CI). Run the `hasBin` check after every run that rewrote a lockfile; see "A Lockfile Entry Can Lose `hasBin`" below.

## When to Use This Skill

- User mentions outdated packages or wants to update dependencies
- Security vulnerabilities found via `pnpm audit`
- Need to optimize `dependencies` vs `devDependencies`
- Removing unused packages from `package.json`
- Pre-release or post-feature dependency cleanup
- General package maintenance or housekeeping tasks

For comprehensive npm package maintenance, use the **lt-dev:npm-package-maintainer agent** via the maintenance commands.

## Skill Boundaries

| User Intent | Correct Skill |
|------------|---------------|
| "Update npm packages" | **THIS SKILL** |
| "npm audit fix" | **THIS SKILL** |
| "Remove unused dependencies" | **THIS SKILL** |
| "Bring the whole project up to date" | `/lt-dev:maintenance:maintain` — orchestrates framework updates first, then this skill |
| "Update nest-server across a major" | nest-server-updating (owns the migration guides) |
| "Sync the vendored core (`src/core/`)" | nest-server-core-vendoring / nuxt-extensions-core-vendoring |
| "Fix NestJS service" | generating-nest-servers |

### Frameworks come before packages

A CVE inside a **framework-pinned** dependency cannot be closed with an override.
`@lenne.tech/nest-server` pins `better-auth` and the `@nestjs/*` family to exact
versions; overriding past that pin overrules the framework and produces a combination
nobody tested. Raise the framework instead — it ships the patched version.

An override can turn `pnpm audit` green and an API test red. After raising the framework, align the `@nestjs/*` family
to its pin: two copies of `@nestjs/schedule` break the build with a type error that points nowhere near the cause.

Practical consequence: when a security finding sits in a framework-pinned dependency,
**stop and raise the framework** (or report it blocked if no release carries the fix).
Do not force it with an override.

## Related Skills

- `generating-nest-servers` - For NestJS development when dependencies affect the server
- `using-lt-cli` - For Git operations after maintenance
- `nest-server-updating` - For updating @lenne.tech/nest-server (uses this agent internally)
- `coordinating-peer-sessions` - Lockfile and audit work is exclusive per repo; when another session is live in it, claim a cross-cutting finding before fixing it (see `running-check-script` Step 4a) so two sessions do not rewrite one lockfile

## Available Commands

| Command | Mode | Use Case |
|---------|------|----------|
| `/lt-dev:maintenance:maintain` | FULL | Complete optimization (remove unused, recategorize, update all) |
| `/lt-dev:maintenance:maintain-check` | DRY-RUN | Analysis only - see what would be done without changes |
| `/lt-dev:maintenance:maintain-security` | SECURITY | Fast security-only updates (audit vulnerabilities) |
| `/lt-dev:maintenance:maintain-pre-release` | PRE-RELEASE | Conservative patch-only updates before a release |
| `/lt-dev:maintenance:maintain-post-feature` | FULL | Clean up after feature development |

## When to Recommend Each Command

### `/lt-dev:maintenance:maintain` (FULL MODE)
Recommend when user wants:
- Complete dependency optimization
- General maintenance / housekeeping
- "Clean up my dependencies"
- "Update all packages"

### `/lt-dev:maintenance:maintain-check` (DRY-RUN)
Recommend when user wants:
- To see what would change without making changes
- Analysis or audit of current state
- "What packages are outdated?"
- "Check my dependencies"
- Pre-approval before making changes

### `/lt-dev:maintenance:maintain-security` (SECURITY-ONLY)
Recommend when user mentions:
- `pnpm audit` vulnerabilities
- Security issues
- CVEs or security advisories
- "Fix security vulnerabilities"
- Quick/urgent security fixes

### `/lt-dev:maintenance:maintain-pre-release` (PRE-RELEASE)
Recommend when user mentions:
- Preparing for a release
- "Before release"
- Wanting minimal/safe changes only
- Risk-averse updates

### `/lt-dev:maintenance:maintain-post-feature` (POST-FEATURE)
Recommend when user:
- Just finished implementing a feature
- Added new dependencies
- Wants to clean up after development work

## What the Agent Does

The lt-dev:npm-package-maintainer agent performs 4 priorities:

1. **Remove unused packages** - Finds and removes packages not used in the codebase
2. **Optimize categorization** - Moves dev-only packages to devDependencies
3. **Replace deprecated packages** - Detects deprecated packages and replaces them with maintained alternatives
4. **Update packages & manage overrides** - Updates to latest versions with risk-based approach and maintains `pnpm.overrides` entries

All operations ensure `pnpm run build` and `pnpm test` pass before completion.

## Override Safety Rule (Critical)

When the agent ADDS an entry to `pnpm.overrides` (typically to force a security-patched version of a transitive dependency), the override **target** must be a fixed version, never a range like `">=X"`, `"^X"`, or `"~X"`.

| Correct | Incorrect | Why |
|---|---|---|
| `"vite": "7.3.2"` | `"vite": ">=7.3.2"` | `>=` is unbounded — pnpm will install `8.x.y` if available |
| `"@apollo/server": "5.5.0"` | `"@apollo/server": "^5.5.0"` | Defeats the purpose of an override |
| `"vite@>=7.0.0 <7.3.2": "7.3.2"` | `"vite@>=7.0.0 <7.3.2": ">=7.3.2"` | Range on the LEFT selects affected versions; the RIGHT must still be fixed |

**Why this matters:** In April 2026 the TurboOps monorepo received an override `"vite@>=7.0.0 <=7.3.1": ">=7.3.2"` from a security maintenance run. Because the target `">=7.3.2"` was unbounded, pnpm silently installed `vite@8.0.8` (major version jump), which broke peer dependencies in `@nuxt/test-utils`, dropped `drizzle-orm` from `better-auth`, and caused 13 e2e test regressions. The fix was switching every override target to a fixed version.

**Reference implementation:** `https://github.com/lenneTech/nest-server-starter/blob/main/package.json` — canonical example of correctly-written `pnpm.overrides` for the lenne.tech stack. Align with this file when in doubt. The detailed rule is in `@lenne.tech/nest-server/.claude/rules/package-management.md` → "Overrides".

## Override Retention Rule (Critical)

**Raise overrides. Do not delete them.** Every entry in `pnpm.overrides` is there
because a transitive CVE could not be closed any other way, and the parallel
`//overrides` block records which. Treat it as a contract.

⚠️ **A clean `pnpm audit` is not evidence that an override is obsolete** — the audit is
clean *because the override is working*. "No vulnerability reported, so the override
can go" is circular reasoning, and it is precisely how a real maintenance run deleted
20+ security overrides (`axios`, `lodash`, `kysely`, `drizzle-orm`, `unhead`, `qs`,
`hono`, …), re-opening every one of those advisories.

| Situation | Action |
| --- | --- |
| Target below the advisory's fixed-in version | **RAISE** to the highest release in the same major |
| Target at/above fixed-in, package still in the tree | **KEEP** |
| `pnpm why <pkg>` shows the package left the tree | **REMOVE** (entry + its `//overrides` comment), then re-audit |
| Audit is clean | **KEEP** |
| Build breaks after a framework bump | **KEEP** — raise the outdated meta-module instead |

Off-by-one pins are the most common real finding: in one audit, 8 of 36 overrides sat
exactly one patch below their fix (e.g. `vite` pinned to `7.3.2` when the advisory was
fixed in `7.3.5`) — exact, maintained-looking, and still vulnerable.

## An Override Key Is a PIN, Not a Floor (Critical)

**A pnpm override key is matched against the REQUESTED RANGE a parent declares, not against the version that would resolve.** So even a "safely floored" key like `'pkg@>=1.0.0 <1.5.0': '1.5.0'` fires whenever it intersects a parent's declared range — and then PINS the tree to the target. It does not mean "at least 1.5.0".

Consequence: **an override stops being harmless the moment its target falls behind the newest release in its major.** It silently becomes a *downgrade lock*, holding the package back while presenting itself as a security measure.

Proven, not assumed — probe key `'fast-xml-parser@<5.6.0': '5.9.0'`, a window the natural resolve (5.11.0) does not satisfy, still fired and installed 5.9.0, because the parent requests `^5.5.6`.

Found in **three** lt repos in one session (2026-08-22):

| Repo | Entry | Held at | Would resolve to |
|---|---|---|---|
| nest-server-starter | `@hono/node-server` | 2.0.11 | 2.1.1 |
| nest-server-starter | `hono` | 4.12.34 | 4.13.3 |
| nest-server-starter | `axios` | 1.18.1 | 1.19.0 |
| lt-monorepo | `fast-xml-parser` | 5.10.1 | 5.11.0 |

Worse shapes to look for specifically:

- **A bare key pins EVERY version.** `'@hono/node-server': '1.19.14'` sat five lines above `'@hono/node-server@<2.0.10': '2.0.11'` in one file — the bare key claims the whole tree, *below* the patched line, while the comment above the ranged entry claimed the opposite. **One rule per package.**
- **A bare key can drag a package across a MAJOR, in either direction.** `js-yaml: 4.3.1` force-*downgraded* `@nestjs/swagger`'s own `^5` dependency; `ajv: 8.20.0` dragged `ajv@6` consumers up across a major that changes the export shape.
- **Lockstep violations.** When the framework declares a package as an ordinary dependency (`nodemailer`, `ws`), an override target BELOW it puts a second, older copy in the tree next to the declared one under `shamefullyHoist`.

### The only non-circular test: two FRESH resolves

This does **not** contradict the Override Retention Rule above — it sharpens it. "Audit is clean → KEEP" is right when the audit ran *with* the override, because the override is why it is clean. The honest question is what happens **without** it:

```bash
# A: with the overrides block          B: with the block stripped
pnpm install --lockfile-only           pnpm install --lockfile-only
# then diff the resolved versions, and run `pnpm audit` on BOTH
```

Read the diff:

| Result | Verdict |
|---|---|
| B reintroduces a vulnerable version | **LOAD-BEARING** — keep, and raise the target to the newest in the major |
| B resolves HIGHER and audit is clean in both | **DOWNGRADE LOCK** — remove, or re-point |
| No difference at all | **INERT** — keep only if `pnpm why` still finds the package; document that it is latent |

⚠️ **Diffing against the COMMITTED lockfile proves nothing** — it already carries the pinned versions, so every entry looks load-bearing. Both resolves must be fresh. A maintenance run in this stack got this wrong on its first attempt and had to redo the whole comparison.

Check every target against `npm view <pkg> versions` on each run, and **raise the key and the target together**.

## `auditConfig.ignoreGhsas` Is Hoisted and Never Expires (Critical)

`pnpm`'s `auditConfig.ignoreGhsas` / `.ignoreCves` are not ordinary settings — and in this stack they are not local either. Since **lt CLI 1.42.0** `auditConfig` is in the hoist whitelist (`NESTED_ARRAY_FIELDS` in `cli/src/lib/hoist-workspace-pnpm-config.ts`), so a suppression written in a template applies **workspace-wide in every generated project**, across every major range of the suppressed package. pnpm's `auditConfig` has **no expiry**.

**A stale suppression is therefore worse than no suppression** — it silently covers advisories nobody assessed.

Most entries are written when GitHub's advisory range is momentarily too broad (a blanket `<= X` sweeping up patched backports). Those ranges get narrowed later, and the entry's justification evaporates without anything announcing it.

**Every entry needs a written removal condition and a verification date**, and every maintenance run must re-check them:

```bash
# strip auditConfig, re-resolve, re-audit — does the advisory actually still fire?
pnpm install --lockfile-only && pnpm audit
```

Found live in lt-monorepo (2026-08-22): `GHSA-mh99-v99m-4gvg` (HIGH) suppressed since 2026-07-30 on a range that had since been narrowed to per-major windows, so the installed version no longer matched. Its own removal condition was met verbatim and nothing had re-read it.

## `minimumReleaseAgeExclude`: Our Own Packages, Never a Version (Critical)

`minimumReleaseAge: 1440` refuses any package published inside the last 24 hours, so a
compromised release has to survive a day of public scrutiny before it can enter an install.
That reasoning is about a **foreign** release. The packages from this stack's own release
pipeline (`@lenne.tech/nest-server`, `@lenne.tech/nuxt-extensions`, `@lenne.tech/bug.lt`)
are scrutinised in that pipeline, by people you can ask, so they are exempt. **Kai's decision,
2026-10-06.** Everything else keeps the full 1440 minutes.

**List them by NAME, never with a version:**

```yaml
minimumReleaseAgeExclude:
  - '@lenne.tech/nest-server'
  - '@lenne.tech/nuxt-extensions'
  - '@lenne.tech/bug.lt'
```

An Angular app on `@lenne.tech/ng-base` (`angular.json`) adds `'@lenne.tech/ng-base'` to that list: the bug.lt
reporter ships inside it, from the same pipeline. A `'@lenne.tech/*'` entry, as ng-base-starter ships it, already
covers it. A Nuxt project does not add it.

**A version-bound entry cannot survive its own purpose.** It stops doing anything the moment
that version passes the 24-hour window or leaves the tree, and then it sits there reading like
standing policy. This is the same decay as a stale `ignoreGhsas` above, with an even shorter fuse:
the entry is dead within a day of being written.

Two live cases, both found by reading the file rather than by any tool:

| Where | Entry | What happened |
| --- | --- | --- |
| `offers`, 2026-10-06 | `'@lenne.tech/nest-server@11.41.5'` | Inert for 4.9 days. Its own comment said "delete at the next dependency change, not later"; a dependency change that touched nine overrides went past it. |
| `nest-server-starter`, 2026-08-22 | six `@nestjs/*@11.1.29` lines, each listed twice | Written by `pnpm audit --fix` during a bump. The project then declared 11.2.1, so none resolved anywhere. |

A version-less entry has no such failure mode: it covers the version that resolves today and every
next one, and it only needs revisiting when a package leaves the stack.

**Verify the LIST is what grants the exception, not a disabled policy.** A passing install proves
nothing by itself: the same green run happens if `minimumReleaseAge` was never read. Take one
entry out and expect a refusal:

```bash
# with the entry removed, a fresh own-package release must be REJECTED:
pnpm install --frozen-lockfile
# ✗ [ERR_PNPM_MINIMUM_RELEASE_AGE_VIOLATION] @lenne.tech/nest-server@11.42.6 was published
#   at 2026-10-06T10:04:50Z, within the minimumReleaseAge cutoff
```

**Changing a version-bound entry has a trap of its own,** and it is the reason to stop writing
them. Rewriting `...@11.42.5` to `...@11.42.6` makes the next install refuse, because the lockfile
still holds 11.42.5 and nothing excludes it any more. The error suggests `pnpm clean --lockfile`,
which re-resolves everything; in a project with 71 overrides that moves far more than intended.
Reset the lockfile to its committed state instead, make every manifest change, then install once.

**What does NOT belong here:** a foreign package, because a fix is urgently needed. That is what
the window is for. If such an exception is ever unavoidable it carries a date, a reason, and a
removal condition, and then somebody has to actually re-read it, which is exactly what failed
twice above.

## A Lockfile Entry Can Lose `hasBin` (Critical)

`hasBin: true` on an entry in `pnpm-lock.yaml` is what makes pnpm link that package's executables. An entry
without it still installs, `--frozen-lockfile` included, but its executable is never linked, and the first install
script that calls it fails far from the cause: bcrypt's `node-gyp-build: not found` in CI is the typical symptom.

**Cause:** `pnpm install --fix-lockfile` clears `hasBin` and `deprecated` on every entry before it re-resolves, and
pnpm 11 reuses unchanged entries without reading their manifest, so only the re-resolved entries get the fields back.
Fixed in **pnpm 11.28.6** ([pnpm/pnpm#6600](https://github.com/pnpm/pnpm/issues/6600),
[pnpm/pnpm#6784](https://github.com/pnpm/pnpm/pull/6784)); the bug goes back to pnpm 8.

Measured 2026-11-07 in a throwaway project with `bcrypt`:

| pnpm | Sequence | Result |
|---|---|---|
| 11.28.5 | manifest change, then `install --fix-lockfile` | `hasBin` entries 3 → 1; a clean frozen install has no `node-gyp-build` link for bcrypt |
| 11.28.5 | `update --depth Infinity` in a single project (13 versions moved), `update -r --depth Infinity` in a workspace with overrides | every `hasBin` kept |
| 11.28.10, 11.28.11 | the same `install --fix-lockfile` | every `hasBin` kept |

Reported from a project rollout the same day: after `update --depth Infinity` and `install --fix-lockfile` on
pnpm 11.28.5 the lockfile went from 112 `hasBin` entries to 29, and every CI install failed on bcrypt. Replayed on
that commit's parent with its manifest changes, one command at a time (112 entries before):

| pnpm | Command | `hasBin` entries after |
|---|---|---|
| 11.28.5 | `update --depth Infinity` / `update -r --depth Infinity` / plain `install` | 115 / 117 / 113 |
| 11.28.5 | `install --fix-lockfile` | 35 |
| 11.28.5 | `update --depth Infinity`, then `install --fix-lockfile` | 5 |
| 11.28.10 (`packageManager` raised) | `install --fix-lockfile` | 113 |

The loss comes from `--fix-lockfile`, and an update before it widens it; the check below catches it either way.

1. **pnpm at 11.28.6 or later, through `packageManager`.** A `packageManager` field below `pnpm@11.28.6` is raised in
   the same maintenance run; nuxt-base-starter's field is the reference. A newer pnpm on the machine changes nothing
   while the pin stays low: inside the project pnpm runs the pinned version (measured: `npx pnpm@11.28.10 --version`
   printed `11.28.5` there).
2. **A plain `pnpm install` repairs a lockfile that no longer matches its manifest.** `--fix-lockfile` is for a
   lockfile pnpm rejects as broken, and only on pnpm 11.28.6 or later.
3. **After every run that rewrote a lockfile, run the check** next to each `pnpm-lock.yaml` the run changed. It lists
   the entries that kept their version but lost `hasBin` since the last commit; a package that changed version or left
   the tree is not listed. Empty output is the pass:

   ```bash
   hasbin() { awk '/^packages:/{p=1;next} /^[^ ]/{p=0} p&&/^  [^ ]/{k=$(1)} p&&/^    hasBin: true/{print k}' | sort -u; }
   entries() { awk '/^packages:/{p=1;next} /^[^ ]/{p=0} p&&/^  [^ ]/{print $(1)}' | sort -u; }
   comm -23 <(git show HEAD:./pnpm-lock.yaml | hasbin) <(hasbin < pnpm-lock.yaml) | comm -12 - <(entries < pnpm-lock.yaml)
   ```

4. **Repair re-resolves the listed entries.** A plain `pnpm install` and `--fix-lockfile` keep the damaged entry, on
   11.28.10 as well (measured), so neither brings `hasBin` back. What does, measured on 11.28.10. In a pnpm
   workspace (`pnpm-workspace.yaml`, one lockfile at the root) the `update` routes run at the root with `-r`: without
   it they answer "Already up to date" and repair nothing, while in a single project `pnpm -r update <pkg>` repairs
   nothing.

   | Route | Effect |
   |---|---|
   | `pnpm update <pkg> --depth Infinity` per listed entry; in a workspace `pnpm -r update <pkg> --depth Infinity` | re-resolves exactly those, within their ranges; the route inside a maintenance run |
   | the last good lockfile (`git show <commit>:./pnpm-lock.yaml > pnpm-lock.yaml`), then the change again with a plain `pnpm install` | every entry restored, smallest diff; for damage that is already committed |
   | `pnpm update --depth Infinity`; in a workspace `pnpm -r update --depth Infinity` | every entry restored, and every package moves within its range |

   Temporary overrides that force the listed packages to re-resolve work too, and they repaired the reported
   project; they come out again in the same change. A damage that is already committed does not show in the diff
   against `HEAD`; the commit that brought it in is where the count drops:

   ```bash
   git log --format=%h -20 -- pnpm-lock.yaml | while read h; do echo "$h $(git show "$h:./pnpm-lock.yaml" | grep -c 'hasBin: true')"; done
   ```

## Vulnerability Resolution Workflow

When `audit` reports vulnerabilities, resolve them in this order. Most are fixable without a major upgrade or a framework bump — escalation is the last resort, not the first diagnosis.

1. **Group by root advisory, not by symptom.** A dozen findings usually collapse to two or three transitive root packages — follow each finding's `via` chain down to the leaf. Fix the root once and every dependent clears (e.g. a single `uuid` override clears the whole Apollo + compodoc + gaxios chain).
2. **Read the advisory's fixed-in version**, then pick the highest release within the SAME major (`npm view <pkg> versions` / `pnpm view`). The target must be `>=` the fixed-in version; confirm this explicitly, it is the #1 silent-failure trap.
3. **Write a scoped override to that fixed version.** Use a global key (`"pkg": "x.y.z"`) when every instance must move; use a version-selector key (`"pkg@<bad-range>": "x.y.z"` or `"pkg@<exact-bad>": "x.y.z"`) when other majors must stay (e.g. force `minimatch@3.0.8 → 3.1.5` without touching the 9.x/10.x installs glob/ts-morph/nodemon need). npm overrides are GLOBAL by default — one bare key governs every nested instance.
4. **Re-install, then re-audit and confirm 0.** If a package you overrode still appears: the target is below the fixed-in version (off-by-one) or the selector missed the vulnerable instance. Fix the override — never leave it as "blocked".
5. **Prefer REMOVAL over override for unused direct deps.** A direct dependency that is never imported AND not required by the framework manifest can drag in a large vulnerable subtree and force several overrides just to patch it. Removing it is cleaner than overriding its transitives — and lets you delete the overrides that existed only for its chain. Before keeping any package "to be safe", verify it is genuinely framework-required by checking the framework's own `package.json` (`dependencies` / `peerDependencies`) — a "framework-mirror" assumption that the framework does not actually back is a removal candidate, not a keeper.
6. **Only then consider a major upgrade or framework update.** "Needs the next nest-server release" is valid only after steps 1–5 are genuinely exhausted.

## Quick Guidance

- **User unsure?** → Recommend `/lt-dev:maintenance:maintain-check` first (safe, no changes)
- **Security urgent?** → Recommend `/lt-dev:maintenance:maintain-security` (fast, focused)
- **Before release?** → Recommend `/lt-dev:maintenance:maintain-pre-release` (conservative)
- **General cleanup?** → Recommend `/lt-dev:maintenance:maintain` (comprehensive)

## Reference Templates for Complex Version Constellations

When dependency conflicts or unclear version combinations arise during maintenance, the lenne.tech starter templates provide validated package constellations as reference:

| Project Type | Raw `package.json` URL |
|--------------|------------------------|
| Frontend (`projects/app/`, `packages/app/`) — Nuxt/Vue | https://raw.githubusercontent.com/lenneTech/nuxt-base-starter/main/package.json |
| Backend (`projects/api/`, `packages/api/`) — NestJS | https://raw.githubusercontent.com/lenneTech/nest-server-starter/main/package.json |
| Framework core — `@lenne.tech/nest-server` | https://raw.githubusercontent.com/lenneTech/nest-server/main/package.json |

**When to consult the templates:**
- `ERESOLVE` errors or peer dependency warnings during install
- Major version upgrades affecting multiple related packages (e.g., `@nestjs/*`, `nuxt` + modules)
- Uncertainty whether a framework package version combination is valid
- Looking up canonical `pnpm.overrides` entries for known transitive CVEs

**How to apply:** Fetch the raw `package.json` via WebFetch and diff against the current project. Use the starter versions as ground truth for framework core + direct ecosystem. Do NOT blindly downgrade project-specific dependencies to match the starter.

**Override documentation pattern:** The starter uses a parallel `//overrides` block in `package.json` with one comment per override (CVE / transitive chain / removal condition). Mirror this pattern when adding new overrides — undocumented overrides accumulate and become unmaintainable. The full rule is in `@lenne.tech/nest-server/.claude/rules/package-management.md` → "Overrides".
