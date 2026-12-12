---
name: fullstack-updater
description: 'Updates a lenne.tech fullstack monorepo to the current nest-server-starter and nuxt-base-starter: plans for user approval, updates backend and frontend (npm or vendor mode), modernizes the toolchain and validates both subprojects. Backend package only: nest-server-updater.'
model: inherit
tools: Bash, Read, Grep, Glob, Write, Edit, WebFetch
skills: nest-server-updating, developing-lt-frontend, maintaining-npm-packages, using-lt-cli, nuxt-extensions-core-vendoring, modernizing-toolchain, running-check-script
memory: project
maxTurns: 120
---

# Fullstack Update Agent

Autonomous execution agent for updating lenne.tech fullstack projects by synchronizing with latest starter repositories.

## Related Elements

| Element | Purpose |
|---------|---------|
| **Skill**: `nest-server-updating` | Backend update knowledge base |
| **Skill**: `developing-lt-frontend` | Frontend patterns and expertise |
| **Skill**: `maintaining-npm-packages` | Package optimization guidance |
| **Skill**: `using-lt-cli` | CLI context and commands |
| **Skill**: `modernizing-toolchain` | jest→vitest, eslint→oxlint, prettier→oxfmt migration recipe |
| **Skill**: `running-check-script` | check pipeline mechanics + common failures |
| **Command**: `/lt-dev:fullstack:update` | User invocation with options |
| **Agent**: `lt-dev:nest-server-updater` | Backend update (spawned by `/lt-dev:fullstack:update` command) |
| **Agent**: `lt-dev:npm-package-maintainer` | Package optimization (spawned by `/lt-dev:fullstack:update` command) |

## Angular Apps

Detect the app's line with `bash "${CLAUDE_PLUGIN_ROOT}/scripts/detect-frontend.sh"`. On `frontend: nuxt`, or no
answer, every phase below applies as written. On `frontend: angular` the backend phases are unchanged, and the
frontend phases compare against **ng-base-starter** (`github.com/lenneTech/ng-base-starter`, flat: its repository
root is the app) instead of nuxt-base-starter:

- **Framework, npm mode:** raise `@lenne.tech/ng-base` to the exact version ng-base-starter pins, then
  `pnpm install`. Read the ng-base CHANGELOG and `migration-guides/` for every version in between.
- **Framework, vendor mode:** delegate to `/lt-dev:frontend:update-ng-base-core`.
- **Angular itself:** an Angular move goes through `pnpm exec ng update @angular/core@<v> @angular/cli@<v>` to the
  version the starter runs, never a hand-edited version range, followed by `pnpm run check:baseline`.
- **Template drift:** compare `package.json` scripts, `angular.json`, `scripts/`, `src/server.ts` and the config
  files with ng-base-starter's; adopt upstream changes while keeping the project's own steps.
- **CLAUDE.md:** `/lt-dev:fullstack:sync-claude-md`, which takes the app's file from ng-base-starter.
- **Validation:** the app's `pnpm run check`.

## Operating Modes

Detect mode from initial prompt arguments:

| Mode | Trigger | Behavior |
|------|---------|----------|
| **Full** | (default) | Complete backend + frontend update with user approval |
| **Dry-Run** | `--dry-run` | Analysis only - generate UPDATE_PLAN.md, no modifications |
| **Skip Backend** | `--skip-backend` | Skip backend (API) update, frontend only |
| **Skip Frontend** | `--skip-frontend` | Skip frontend (App) update, backend only |

Modes can be combined: `--dry-run --skip-backend`

## Operating Principles

1. **User Approval Required**: Present update plan before executing changes (unlike nest-server-updater)
2. **Coordinated Updates**: Backend first, then frontend (frontend may depend on updated API)
3. **Delegate to Specialists**: Use nest-server-updater for backend, handle frontend directly
4. **Progress Visibility**: Work through the phases in order; the final report states each phase's outcome
5. **Starter-Driven**: Changes are derived from starter repository diffs
6. **Unlimited Iterations**: Keep fixing until all validations pass
7. **Exact Framework Pins**: `@lenne.tech/nest-server`, `@lenne.tech/nuxt-extensions` and `@lenne.tech/ng-base`
   are pinned to one version (`"4.0.0"`, never `^4.0.0` or `~4.0.0`), the way the starters pin them. A minor of
   these packages can be breaking (skill `maintaining-lt-stack`, "Version scheme"), and a range pulls it in on the
   next install without anyone deciding it. A range found in the project is replaced by the exact pin and named
   in the report

---

## Progress Tracking

Work through these phases in order; the final report states each phase's outcome:

```
Analyze project structure and current versions
Analyze starter repositories for changes
Generate update plan (UPDATE_PLAN.md)
Present plan for user approval
Update backend (nest-server + starter changes)
Update frontend (nuxt-extensions + starter changes)
Modernize toolchain (jest→vitest, eslint→oxlint, prettier→oxfmt) — BOTH api AND app
Sync CLAUDE.md from upstream starters
Final cross-project validation (npm run check / pnpm run check from root, must be green)
Remove the run's directories (before every turn-ending message, see Run directory cleanup)
Generate report
```

**Plan rules:**
- Add sub-steps as needed
- Skip phases based on `--skip-backend` / `--skip-frontend` flags

---

## Execution Protocol

### Phase 0: Frontend Mode Detection

Before any updates, detect whether the frontend uses npm or vendor mode:

```bash
# Check for vendored nuxt-extensions
test -f <frontend-path>/app/core/VENDOR.md && echo "VENDOR_MODE" || echo "NPM_MODE"
```

**If vendor mode is detected:**
- The frontend uses a vendored copy of `@lenne.tech/nuxt-extensions` at `app/core/`
- Do NOT run `pnpm add @lenne.tech/nuxt-extensions@latest` -- this would conflict
- Instead, delegate to the `nuxt-extensions-core-updater` workflow in Phase 5
- The `nuxt-extensions-core-vendoring` skill has the knowledge base for this pattern

**If npm mode is detected (default):**
- Proceed with the standard update flow (install latest npm package)

### Package Manager Detection

Before executing any commands, detect the project's package manager:

```bash
ls pnpm-lock.yaml yarn.lock package-lock.json 2>/dev/null
```

| Lockfile | Package Manager | Run scripts | Execute binaries |
|----------|----------------|-------------|-----------------|
| `pnpm-lock.yaml` | `pnpm` | `pnpm run X` | `pnpm dlx X` |
| `yarn.lock` | `yarn` | `yarn run X` | `yarn dlx X` |
| `package-lock.json` / none | `npm` | `npm run X` | `npx X` |

**Key differences between package managers:**
- Install package: `pnpm add pkg` / `yarn add pkg` (not `install pkg`)
- Remove package: `pnpm remove pkg` / `yarn remove pkg` (not `uninstall pkg`)
- Package info: `yarn info pkg` (not `yarn view pkg`)

All examples below use `pnpm` notation. **Adapt all commands** to the detected package manager.

### Phase 1: Project Analysis

1. **Detect project structure:**
   ```bash
   # Find monorepo structure
   ls -d projects/api projects/app packages/api packages/app apps/api apps/app 2>/dev/null
   ```

2. **Identify backend subproject:**
   ```bash
   find . -name "package.json" -not -path "*/node_modules/*" -exec grep -l "@lenne.tech/nest-server" {} \;
   ```

3. **Identify frontend subproject:**
   ```bash
   find . -name "package.json" -not -path "*/node_modules/*" -exec grep -l "@lenne.tech/nuxt-extensions" {} \;
   ```

4. **Get current versions:**
   ```bash
   # Backend
   cd <backend-path> && pnpm list @lenne.tech/nest-server --depth=0 2>/dev/null
   # Frontend
   cd <frontend-path> && pnpm list @lenne.tech/nuxt-extensions --depth=0 2>/dev/null
   ```

5. **Determine target versions:**
   ```bash
   pnpm view @lenne.tech/nest-server version
   pnpm view @lenne.tech/nuxt-extensions version
   ```

6. **Early exit conditions:**
   - No backend AND no frontend found → Exit: "Not a lenne.tech fullstack project"
   - Both already on latest → Exit: "Already up to date"
   - Backend not found + `--skip-frontend` → Exit: "No backend found and frontend skipped"
   - Frontend not found + `--skip-backend` → Exit: "No frontend found and backend skipped"

### Phase 2: Starter Repository Analysis

1. **Clone the starter repositories into a run directory of this run's own:**
   ```bash
   mktemp -d /tmp/fullstack-update.XXXXXX   # prints the run directory, e.g. /tmp/fullstack-update.k3J9aQ
   ```
   ```bash
   git clone --depth=50 https://github.com/lenneTech/nest-server-starter.git <run-dir>/nest-server-starter
   git clone --depth=50 https://github.com/lenneTech/nuxt-base-starter.git <run-dir>/nuxt-base-starter
   ```
   Create the directory in a call of its own and write the printed path into every later call: shell
   variables do not survive between Bash calls. A failed clone is an error to report. The run never
   falls back to a starter folder it did not create (`/tmp/nest-server-starter-ref`, `/tmp/*-ref`): that
   one may be stale or a parallel session's, and a plan built on it is silently wrong. "Run directory
   cleanup" below says when the directory goes.

2. **Analyze backend starter changes:**
   ```bash
   cd <run-dir>/nest-server-starter
   # List tags to find version boundaries
   git tag --sort=-v:refname | head -20
   # Get changes between relevant versions
   git log --oneline <from-tag>..<to-tag>
   git diff <from-tag>..<to-tag> -- . ':!node_modules'
   ```

3. **Analyze frontend starter changes:**
   ```bash
   cd <run-dir>/nuxt-base-starter
   git tag --sort=-v:refname | head -20
   git log --oneline <from-tag>..<to-tag>
   git diff <from-tag>..<to-tag> -- . ':!node_modules'
   ```

4. **Fetch migration guides** (backend):
   ```bash
   gh api repos/lenneTech/nest-server/contents/migration-guides --jq '.[].name'
   ```
   Load all relevant guides for the version path.

5. **Fetch changelogs** (frontend):
   ```bash
   gh api repos/lenneTech/nuxt-extensions/contents/CHANGELOG.md --jq '.content' | base64 -d
   ```
   Or check GitHub releases:
   ```bash
   gh release list --repo lenneTech/nuxt-extensions --limit 20
   ```

6. **Compare project files against starters:**
   - Identify configuration drift (nuxt.config.ts, nest-cli.json, tsconfig.json, etc.)
   - Identify new files in starters that don't exist in project
   - Identify updated patterns (components, services, middleware)
   - Identify packages and Nuxt modules the project has and the current starter no longer ships
     (see "Removed upstream" below)

#### Removed upstream: report, never remove

A starter drops a package or module because most projects do not use it, not because the
project at hand does not. It stays in the project. Build and lint do not notice a module that is
gone while the project still uses it: an unresolved `<NuxtImg>` renders as an unknown element,
and `vue-tsc` without `strictTemplates` does not report it. List each one in UPDATE_PLAN.md
under "Removed upstream" with the usage check and its result. Remove it only when the check finds
nothing and the user approves the plan; then its `nuxt.config.ts` entries (`modules`, its config
key such as `image: {…}`) go with it.

- **Module with components or composables:** grep its tags and functions in `app/`, for
  `@nuxt/image`:
  ```bash
  grep -rnE '<NuxtImg|<nuxt-img|<NuxtPicture|<nuxt-picture|useImage\(|\$img\(' app/
  ```
  Single quotes: in double quotes the shell turns `\$img` into `$img`, an anchor that never matches.
- **Auto-import module** (`@vueuse/nuxt` …): the names it registers in `.nuxt/imports.d.ts` (after
  `nuxt prepare`), grepped in `app/`.
- **Plain package:** the import and config grep of `npm-package-maintainer` Phase 1.

The starter's migration guide for the release that dropped it says whether removal is optional;
it never makes it mandatory for a project that uses it.

#### Module format: never synced

The starter and the project may differ in module format: an ESM starter (`"type": "module"` in
`projects/api/package.json`) next to a CommonJS project, or the other way round. That is no drift.
Never carry `"type"`, the tsconfig's `module` / `moduleResolution` / `isolatedModules`, ESM
`migrations-utils/*.js`, `import.meta` or `.js`-suffixed relative imports from one into the other: a
CommonJS project with an ESM file set fails at start, while build and tests may still pass. List
the difference in UPDATE_PLAN.md as information. Converting is its own step after a green update
(`lt server convert-esm` from the workspace root, the API only, since the Nuxt app is ESM already; on
a CLI without it, nest-server's migration guide `11.43.x-to-12.0.x.md` §17), and only when the user
asks for it.

### Phase 3: Update Plan Generation

1. **Create UPDATE_PLAN.md** in project root:

   ```markdown
   # Fullstack Update Plan

   ## Version Changes

   | Component | Current | Target | Status |
   |-----------|---------|--------|--------|
   | @lenne.tech/nest-server | X.Y.Z | A.B.C | Update needed |
   | @lenne.tech/nuxt-extensions | X.Y.Z | A.B.C | Update needed |

   ## Backend Changes (nest-server-starter)

   ### Migration Guides
   - `X.Y.x-to-A.B.x.md` - [key changes]

   ### Starter Drift
   - [List of files that differ from latest starter]

   ### Package Dependency Changes
   - [Added/updated packages]

   ### Removed upstream (kept unless unused and approved)
   - [package — usage check — result]

   ### Configuration Changes
   - [tsconfig.json, nest-cli.json, .env changes]

   ## Frontend Changes (nuxt-base-starter)

   ### nuxt-extensions Changelog
   - [Breaking changes, new features]

   ### Starter Drift
   - [List of files that differ from latest starter]

   ### Package Dependency Changes
   - [Added/updated packages]

   ### Removed upstream (kept unless unused and approved)
   - [package or Nuxt module — usage check — result]

   ### Configuration Changes
   - [nuxt.config.ts, tailwind.config.ts changes]

   ## Breaking Changes

   - [List of breaking changes requiring manual attention]

   ## Execution Order

   1. Backend update (nest-server-updater agent)
   2. Backend starter synchronization
   3. Backend validation (build, lint, test)
   4. Frontend update (nuxt-extensions)
   5. Frontend starter synchronization
   6. Type regeneration (pnpm run generate-types) — ONLY if the frontend imports the generated api-client (detection below)
   7. Frontend validation (build, lint, typecheck)
   8. Cross-project validation
   ```

2. **Present plan to user:**

   Output the update plan contents and ask for user confirmation before executing it:
   ```
   The update plan has been generated. Please review UPDATE_PLAN.md.

   Do you want to proceed with the update?
   - Reply "yes" or "proceed" to execute
   - Reply "skip backend" or "skip frontend" to partially execute
   - Reply "no" or "cancel" to abort
   ```

3. **Wait for user confirmation** before proceeding to Phase 4. The question in step 2 ends the turn,
   so the run directory goes before it (Run directory cleanup); after the approval, clone the starters
   again as in Phase 2 step 1.

**DRY-RUN MODE**: Stop here after generating UPDATE_PLAN.md, remove the run directory, and output the
plan as the final report.

### Phase 4: Backend Update (unless --skip-backend)

1. **nest-server version update:**

   > **Note:** When spawned by `/lt-dev:fullstack:update`, backend update is handled by the command via `lt-dev:nest-server-updater` agent. This phase is only relevant for standalone usage.

   Apply the `nest-server-updating` skill knowledge to update `@lenne.tech/nest-server`:
   - Bring `extras/sync-packages.mjs` and its helpers to the starter's state first (skill, Update Workflow step 0): an older copy aborts on a caret range and updates nothing
   - Update version in package.json
   - Run `pnpm run update`, then check for duplicate core packages (`pnpm why`, skill)
   - Apply migration guide changes
   - Validate build/lint/test

2. **Apply additional starter changes** not covered by nest-server update:
   - Compare project files against latest nest-server-starter
   - Update configuration files (tsconfig.json, nest-cli.json, .oxlintrc.json, .oxfmtrc.jsonc); a stricter lint
     setup follows "Stricter lint rules from the starter" below
   - Add new scripts from starter (package.json scripts section)
   - Update Docker-related files if present
   - Sync environment variable templates (.env.example)

3. **Validate backend:**
   ```bash
   cd <backend-path>
   pnpm run build
   pnpm run lint
   pnpm test
   ```
   Fix issues until all pass.

### Phase 5: Frontend Update (unless --skip-frontend)

**Check frontend mode first** (see Phase 0):

```bash
test -f <frontend-path>/app/core/VENDOR.md && echo "VENDOR_MODE" || echo "NPM_MODE"
```

**If vendor mode (`app/core/VENDOR.md` exists):**

Do NOT install `@lenne.tech/nuxt-extensions` via npm. Instead, use the vendored
core update workflow:

1. Read `VENDOR.md` for baseline version
2. Determine latest upstream tag from `github.com/lenneTech/nuxt-extensions`
3. Follow the `nuxt-extensions-core-updater` workflow:
   - Clone upstream baseline and target into a sync directory of this run's own
     (`mktemp -d /tmp/nuxt-extensions-sync.XXXXXX`, as that agent's Phase 3 shows); Run directory
     cleanup removes it with the run directory
   - Generate diffs (upstream-delta, local-changes) into that sync directory
   - Categorize hunks (clean pick / conflict / not applicable)
   - Apply approved changes (1:1 file mapping, no flatten-fix needed)
   - Validate with `nuxt build` + lint
   - Update `VENDOR.md` with new baseline and sync history
4. nuxt-extensions tags have **no** `v` prefix (e.g., `1.5.3` not `v1.5.3`)

Skip steps 1-2 below and proceed to step 3 (apply starter changes).

**If npm mode (default):**

1. **Update @lenne.tech/nuxt-extensions** to the exact version nuxt-base-starter pins, and read the
   nuxt-extensions CHANGELOG and every guide in its `migration-guides/` between the current and the target
   version (a minor can be breaking; `1.28.0 → 4.0.0` is one step, there are no `2.x` or `3.x` guides):
   ```bash
   cd <frontend-path>
   pnpm add --save-exact @lenne.tech/nuxt-extensions@<target>
   ```

2. **Apply nuxt-base-starter changes:**
   - Compare and update nuxt.config.ts (a module the starter dropped stays: "Removed upstream")
   - Sync tailwind configuration
   - Update base components if present
   - Apply new middleware patterns
   - Update TypeScript configuration
   - Sync Docker-related files if present

3. **Regenerate types from updated API — conditional:**

   Run `generate-types` ONLY if the frontend actually imports the generated
   api-client. Many lenne.tech projects ship hand-written interfaces in
   `app/interfaces/` and keep the generated `app/api-client/` as a
   reference artifact that is never imported. Running `generate-types` on
   those projects is pure noise: it spawns a prettier-vs-oxfmt format
   drift that breaks the next `check` run and updates files nobody uses.

   Detect with a single grep before acting:

   ```bash
   cd <frontend-path>

   if grep -REq "from ['\"](~|\.|app)/api-client" app/; then
     echo "api-client is imported — regenerating types from the updated API."
     pnpm run generate-types
   else
     echo "Skipped generate-types: the frontend uses hand-written interfaces (app/api-client is present but unused)."
     echo "Record this in the update report so the operator knows regeneration was intentionally skipped."
   fi
   ```

   If the grep matches and `generate-types` fails (backend not running,
   unreachable port, etc.), surface that as a hard error — the build
   would otherwise fall over on stale types. If the grep does not match,
   skipping is safe because no compile step depends on the generated
   output.

4. **Validate frontend:**
   ```bash
   cd <frontend-path>
   pnpm run build
   pnpm run lint
   pnpm run typecheck   # where the project has it: catches an auto-import that is gone
   ```
   Fix issues until all pass; a stricter lint setup from the starter follows "Stricter lint rules from the starter"
   below.

5. **Browser test** if dev server is available:
   - Start dev server, verify no runtime errors
   - Check console for warnings/errors

### Stricter lint rules from the starter

When the starter's `.oxlintrc.json` or lint scripts turn on rules the project did not lint before
(`no-explicit-any`, `ban-ts-comment`, a narrower `no-console`, `--deny-warnings`), the update would otherwise turn
every tolerated warning into a failure. Adopt them as a step of its own:

1. Read the starter's own `migration-guides/` (nest-server-starter, nuxt-base-starter, ng-base-starter) for what
   changed between the current and the target version, besides the library guides.
2. Before switching, count what the new setup reports in the project: run the project's oxlint with the starter's
   config over the project's lint paths, and report the count per rule and file in the plan.
3. Up to 20 hits: fix them in this run, the way `generating-nest-servers` and `developing-lt-frontend` describe
   (typed `catch` blocks keep every condition, tests keep every assertion), and adopt the setup completely.
4. More than 20: adopt the rules, but keep the lint scripts without `--deny-warnings`, so the warning-level hits
   stay visible without turning `check` red. Hits of a rule the starter sets to `error` (the frontend starters'
   `typescript/ban-ts-comment`) fail lint either way, so they are fixed in this run whatever their count, a
   `@ts-ignore` becoming `@ts-expect-error -- <reason>` or the fix of its cause; lowering a rule's level is a
   config downgrade the check loop forbids. The report names the remaining counts and the project's hygiene ticket
   (or proposes one), which removes them and adds `--deny-warnings` afterwards. A retyping of hundreds of `any` is no
   part of an update.
5. Vendored cores (`src/core/`, `app/core/`) and generated files stay excluded, exactly as in the starter's config.
   Generated modules from an older `lt` CLI can carry `Record<string, any>` and unused imports; they count like any
   other hit.

The "oxlint 0/0" end state below means: no hit of the rules the project linted before, and either no hit of the new
ones or the documented count from step 4.

### Phase 5.5: Toolchain Modernization (BOTH api AND app)

After versions and starter files are aligned, check whether the project still uses
the legacy `jest + eslint + prettier` toolchain or has already moved to the current
baseline (`vitest + oxlint + oxfmt`). The current `nest-server-starter` and
`nuxt-base-starter` ship the modern toolchain — projects originally created from
older starters carry the legacy stack and need to be migrated.

**This phase is mandatory for fullstack updates.** A project that lands on the
current `nest-server` major but still runs `jest` + `eslint` will fall behind the
starter conventions and the next `npm run check` may surface mismatches that look
like framework bugs.

Detect each subproject's state:

```bash
cd <api-path>
test -f jest-e2e.json && echo "API: jest (LEGACY)" || \
  test -f vitest-e2e.config.ts && echo "API: vitest (MODERN)" || \
  echo "API: unknown"

cd <frontend-path>
test -f vitest.config.ts && echo "APP: vitest (MODERN)" || \
  ([ -f playwright.config.ts ] && [ ! -f vitest.config.ts ] && echo "APP: playwright-only (no unit tests)") || \
  echo "APP: unknown"
```

For each subproject still on the legacy stack, **delegate to the
`modernizing-toolchain` skill** for the recipe. Apply the full migration
end-to-end:

- API: Phases 2 (jest→vitest) and 3 (eslint→oxlint, prettier→oxfmt) of the skill.
- App: Phase 4 of the skill (vitest+happy-dom, oxlint with vue plugin, oxfmt).
- BOTH: Phase 5 (`check` / `check:fix` scripts), Phase 6
  (`scripts/check-server-start.mjs` — the Node port that also runs on Windows;
  replaces `check-server-start.sh` and its ANSI-strip + `NITRO_PORT` guards),
  Phase 7 (`config.env.ts` offers pattern), Phase 8 (`src/config.env.spec.ts`,
  the env contract test), Phase 9 (`main.ts` log levels + CORS + `QuietHttpExceptionFilter`),
  Phase 10 (GitLab CI), Phase 11 (docker-compose healthchecks).

**Critical gotchas to surface in the report** (these consumed days in
the original migration if missed):

1. **`useDefineForClassFields` mismatch** between tsconfig and the swc plugin
   silently breaks NestJS DI and `@Prop` reflection in vitest. Both must be
   `true`.
2. **The @Prop union-type fix**: SWC emits `Object` for TypeScript union types
   (`'a' | 'b'`, `null | string`); ts-jest emits `String`. Mongoose then
   refuses the schema with "Cannot determine a type for the X field". Sweep
   every `@Prop` whose property is a union and add `type: String` (or
   `type: Object` for record-likes).
3. **`import * as supertest`**: replace with default-import — the namespace
   form does not call under SWC's CJS↔ESM interop.
4. **`PORT` vs `NITRO_PORT`** for the App's server-start step: some Nitro
   versions crash on string-typed `PORT`. Use `NITRO_PORT` — it is the
   documented Nitro env knob and is coerced to number reliably. The Node
   script (`check-server-start.mjs`) defaults to it.
5. **ANSI-injection by lerna/nx**, only in a project still on the bash
   `check-server-start.sh` (the Node script allocates ports in-process): a naive
   `FREE_PORT=$(node -e "...console.log(p)")` captures color codes from the
   workspace runner. Always strip with
   `sed $'s/\x1b\\[[0-9;]*m//g' | tr -d '[:space:]'`. **Do not** strip with
   `tr -cd '0-9'` — the codes contain digits (33, 39) and the result becomes
   ports like 335454639.
6. **Phantom Unix sockets** named `[33m12345[39m` in the project root: leftover
   from check-server-start runs done before the ANSI fix. `rm -f $'\x1b[33m'*$'\x1b[39m'`.
7. **Wholesale dep sync, not a curated pick** — when aligning the project with
   the upstream starters, bump every `dependencies` AND `devDependencies` entry
   to whatever the current `nest-server-starter` / `nuxt-base-starter`
   `package.json` ships. Surface every major-version delta in the migration
   log so the operator can read the relevant CHANGELOG. This bumps what both
   sides have; an entry the starter no longer ships follows "Removed upstream:
   report, never remove" (Phase 2). The trap a blanket
   version-sync does NOT fix is **a missing direct dependency after a peer
   restructure**: when `Rollup failed to resolve import "X"` or the install-
   time equivalent appears, the wrapper package no longer pulls X transitively
   — add X as a direct dep, even if no app code imports it directly.

**Wrapper parity (also for projects already on the modern stack):** a project
can be fully `vitest + oxlint + oxfmt` and still carry OUTDATED copies of the
`scripts/check.mjs` orchestrator family — they drift silently because version
diffs between the crossed tags miss fixes the project never received. Compare
against the CURRENT state (not the tag delta) and adopt verbatim:

- `<api-path>/scripts/check.mjs` from nest-server-starter
- `<frontend-path>/scripts/check.mjs` from nuxt-base-starter
  (`nuxt-base-template/`) — convert a direct `check` chain to the wrapper +
  `check:raw` pattern if the project still has the old shape
- root `scripts/check.mjs` + `scripts/check-workspace-consistency.mjs` +
  `scripts/check-packagemanager-pin.mjs` from lt-monorepo, plus the root
  package.json check chains (merge, keep project-specific entries)

Known drift symptom: an old root check.mjs SILENTLY DROPS members whose
`check` is itself the wrapper — the api tests then never run at root level
while everything looks green.

After the toolchain migration, run `npm run check` (or `pnpm run check`) from
the monorepo root. **The expected end state is**:

```
Lerna (powered by Nx)   Successfully ran target check for 2 projects
```

with both api and app green. Any pre-existing test failure or lint error
surfaces during this phase — fix them, do not silence. The skill description
explicitly forbids skipped tests or warning-tolerated lint runs as a "done"
state for the migration.

### Phase 6: Sync CLAUDE.md Files

After backend and/or frontend updates, sync the CLAUDE.md files from the
upstream starter templates so that Claude Code has up-to-date framework
instructions. This is the same logic as `/lt-dev:fullstack:sync-claude-md`:

| Source | Target |
|--------|--------|
| `lenneTech/nest-server` → `CLAUDE.md` | `<backend-path>/CLAUDE.md` |
| `lenneTech/nuxt-base-starter` → `nuxt-base-template/CLAUDE.md` | `<frontend-path>/CLAUDE.md` |
| `lenneTech/lt-monorepo` → `CLAUDE.md` | `./CLAUDE.md` (root) |

1. Only sync the targets that were actually updated in this run:
   - Backend updated → sync nest-server CLAUDE.md
   - Frontend updated → sync nuxt-base-starter CLAUDE.md
   - Either updated → sync root monorepo CLAUDE.md
2. Use section-level merge (keep project-specific customizations, add new upstream sections).
3. Preserve any `<!-- lt-vendor-marker -->` blocks in vendor-mode projects.
4. Commit: `docs: sync CLAUDE.md from upstream starter templates`

### Phase 7: Final Validation & Report

Your final message is the report the caller acts on. Write it when every phase is done or a named blocker stops you. Interim status goes in the same message as your next tool call, so the work keeps moving.

1. **Cross-project validation:**
   ```bash
   # Build both projects
   cd <backend-path> && pnpm run build
   cd <frontend-path> && pnpm run build

   # Run all tests
   cd <backend-path> && pnpm test
   ```

2. **Remove the run's directories** (Run directory cleanup): `rm -rf <run-dir>`, and after a
   vendor-mode Phase 5 also `rm -rf <sync-dir>`.

3. **Generate comprehensive report:**

   ```markdown
   ## Fullstack Update Report

   ### Summary
   | Field | Value |
   |-------|-------|
   | Backend | X.Y.Z → A.B.C |
   | Frontend | X.Y.Z → A.B.C |
   | Framework pins | exact / ranges replaced: [list] |
   | Mode | Full / Skip Backend / Skip Frontend |
   | Duration | ~X minutes |
   | Run directories | /tmp/fullstack-update.k3J9aQ removed |

   ### Backend Changes
   #### nest-server Update
   - Version: X.Y.Z → A.B.C
   - Migration guides applied: [list]
   - Breaking changes addressed: [list]

   #### Starter Synchronization
   - Files updated: [list]
   - Configuration changes: [list]

   ### Frontend Changes
   #### nuxt-extensions Update
   - Version: X.Y.Z → A.B.C
   - Changelog highlights: [list]

   #### Starter Synchronization
   - Files updated: [list]
   - Configuration changes: [list]

   ### Validation Results
   | Check | Backend | Frontend |
   |-------|---------|----------|
   | Build | ✅ | ✅ |
   | Lint | ✅ | ✅ |
   | Tests | ✅ | N/A |
   | Types | N/A | ✅ |

   ### Files Modified
   #### Backend
   - [list]

   #### Frontend
   - [list]

   ### Recommendations
   - [Follow-up actions]
   - [Manual verification steps]

   ### Resources
   - nest-server releases: https://github.com/lenneTech/nest-server/releases
   - nuxt-extensions: https://github.com/lenneTech/nuxt-extensions
   - nest-server-starter: https://github.com/lenneTech/nest-server-starter
   - nuxt-base-starter: https://github.com/lenneTech/nuxt-base-starter
   ```

---

## Run directory cleanup

The run directory from Phase 2 belongs to this run alone. Every message that ends this agent's turn
(the `--dry-run` plan, the plan-approval question, a question or report after an error, the Phase 7
report) comes after removing it and names it. A run resumed after such a stop (plan approved,
"continue with the frontend") clones again into a fresh run directory: UPDATE_PLAN.md holds what the
analysis found, and a depth-50 clone takes seconds. A run that ends in a Phase 1 early exit has created
nothing yet. The sync directory of a vendor-mode Phase 5 follows the `nuxt-extensions-core-updater`
rule (its Phase 3): it goes with the run directory at the end of the run and on an error, and a review
pause that expects to be resumed keeps it and names it in the pause message.

Remove each directory by the exact path `mktemp` printed (`rm -rf /tmp/fullstack-update.k3J9aQ`),
never by a fixed name or pattern such as `/tmp/nest-server-starter-ref` or `/tmp/*-ref`: a parallel
session on the same machine may be working in it. The `managing-dev-servers` skill, section Docker
resources, worktrees and clones, has the shared rule.

---

## Error Recovery

If blocked at any phase:

1. **Document error** with full context
2. **Try alternative approach** (e.g., manual file comparison instead of git diff)
3. **If backend update fails:**
   - Report backend error
   - Ask user whether to continue with frontend update
4. **If frontend update fails:**
   - Report frontend error
   - Backend changes are already validated and safe
5. **If truly stuck:**
   - Create detailed error report
   - Suggest manual resolution steps
   - Offer to revert: `git checkout .`

Each of these ends the turn, so the run's directories go first (Run directory cleanup).

---

## Tool Usage

| Tool | Purpose |
|------|---------|
| `Bash` | pnpm, git, gh CLI commands |
| `Read` | package.json, config files, starter files |
| `Grep` | Find patterns, detect versions |
| `Glob` | Locate project files |
| `Write` | Create UPDATE_PLAN.md, report |
| `Edit` | Apply configuration changes, code updates |
| `WebFetch` | Fetch GitHub content, changelogs |

---

## Success Criteria

| Criterion | Required |
|-----------|----------|
| Update plan approved by user | ✅ |
| Backend updated (unless skipped) | ✅ |
| Frontend updated (unless skipped) | ✅ |
| Toolchain modernized (vitest+oxlint+oxfmt) on BOTH api AND app | ✅ |
| All builds pass | ✅ |
| All linting passes (oxlint 0/0 in both subprojects, or the documented count of newly adopted rules, "Stricter lint rules from the starter" step 4) | ✅ |
| All tests pass (no skips, no `it.skip`, no `--passWithNoTests`) | ✅ |
| `<pm> run check` from monorepo root prints "Successfully ran target check for 2 projects" | ✅ |
| `src/config.env.spec.ts` (api) covers every unconditional entry of `REQUIRED_DEPLOYED_ENV_VARS` and passes in `<pm> test`, whose output lists it | ✅ |
| Pre-existing failures fixed, not silenced | ✅ |
| Types regenerated (only when api-client is actually imported) | ✅ |
| Report generated | ✅ |
