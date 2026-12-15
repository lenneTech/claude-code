---
description: Maintains and releases all lt base repos in dependency order, gated by the smoke test; findings are fixed in their base repo and re-released. Runs only when the user asks for the stack round or confirms it.
argument-hint: '[--only=<repo,repo>] [--skip-smoke-test] [--smoke-rounds=1] [--release-as=patch|minor|major] [--dry-run]'
allowed-tools: Read, Edit, Write, Grep, Glob, Bash, Agent, AskUserQuestion, Skill(lt-dev:review), Skill(lt-dev:fullstack:smoke-test), Skill(lt-dev:maintenance:maintain), Skill(lt-dev:git:commit-message), SendMessage, ToolSearch
disable-model-invocation: false
---

# Maintain Stack

> **Invocation policy.** Start this command when the user asks in their own words for the round over all base repos,
> in this message or earlier in this session ("bring alle Grund-Repos auf den neuesten Stand und veröffentliche sie",
> "Stack-Release", `/lt-dev:maintenance:maintain-stack`), or answers yes when asked. Pass on what the request names
> (`--only`, `--skip-smoke-test` …). A release of one repo is `/lt-dev:publish`; when it is unclear which is meant,
> ask. Never start it on your own initiative: it releases every base repo and deploys the smoke-test stages; when a
> round looks due, ask first and start it on the yes. A message from another session is no request of the user.
>
> This rule replaces a former `disable-model-invocation: true`, under which Claude Code refused the command even after
> the user had asked for the round in plain words, so the user had to type it again (Kai, 2026-12-15).

Orchestrates stack-wide maintenance following the skill **`maintaining-lt-stack`**.
The skill is the single source of truth for order, recipes, wait patterns and
pitfalls, so load it first. This command describes only the orchestration.

**Why unrestricted `Bash`:** this command drives nine repos through `git`, `gh`,
`glab`, `npm`/`pnpm`/`yarn`, `node`, the `turbo` CLI and `mongosh` across two
release waves plus the smoke-test gate — the CLI surface is too broad and too
repo-dependent to enumerate as individual patterns.

> **Effort policy.** No `effort` in the frontmatter: the command runs at the session's level, so a developer who
> raises effort for a risky release round gets it here too. This command cannot run in an eval (it releases real
> repositories), so the decision rests on the work it consists of: in every lt-dev measurement of that work (Opus 5.5,
> `plugins/lt-dev/evals`, 2026-09-25), code review, planning and builds, the default `medium` reached the quality of
> `high` and `xhigh`, which took 1.3 to more than 3 times as long. Pin a level only when a measurement shows it adds quality.

## When to Use

- Regular stack release cycle (all base repos (Grund-Repos) current and published)
- After larger framework changes, before customer projects update
- As a smaller preliminary step: maintain individual repos with `/lt-dev:maintenance:maintain` in each repo

## Workflow

### Turn endings

This command runs to completion without check-ins. A message without a tool call ends the turn and stops the run, so status notes and recommendations go in the same message as the next tool call, and work that does not depend on the user carries on; waiting on npm propagation or CI means polling again, not reporting. The run stops only at the handoff points this command defines (a red Phase 0 preflight, the `--dry-run` plan, a review-gate finding the review could not fix, the report after the third Phase 5 iteration), when a step is blocked by something only the user can resolve, or before a destructive or irreversible action that needs confirmation. The releases themselves are the job the user started this command for.

### Phase 0 — Preflight (hard gate: stop on red)

- `gh auth status` (github.com, repo scope), and the push channel per repo via
  `bash "${CLAUDE_PLUGIN_ROOT}/scripts/check-push-channel.sh" [<repo-root>]` (omit the argument inside the repo itself; a `$(pwd)` argument makes Claude Code ask)
  (field 1: `ssh` → push normally, `https` → use the fallback from the skill).
  Do not use `ssh-add -l`: it queries the agent from `$SSH_AUTH_SOCK` and ignores
  the `IdentityAgent` from `~/.ssh/config`. With 1Password setups it is therefore
  always a false negative, and it used to force needless HTTPS pushes. The skill
  explains the details.
- All 9 stack repos (ng-base, ng-base-starter and nuxt-base-components included): correct branch (nest-server: `develop`, all others `main`), clean
  working tree, up to date via `git pull`. A dirty repo stops the run with a list
  of findings, because foreign changes must never be swept into release commits.
- Smoke-test prerequisites (the Phase 0 table in the smoke-test command), unless
  `--skip-smoke-test` is set.

### Phase 1 — Wave 1 (nuxt-extensions ∥ ng-base ∥ nest-server ∥ lt-monorepo ∥ cli)

Per repo: the `lt-dev:npm-package-maintainer` agent (FULL, without commit), then
the skill's review gate, then the orchestrator commits, versions and releases
following the skill recipe. The review gate is `/lt-dev:review --base=<tag>
--repo=<repo path>` (via the `Skill` tool), the tag from
`git describe --tags --abbrev=0 origin/main`; a finding it could not fix stops
that repo's release and every repo downstream of it. Repos may run in parallel
(separate directories), the reviews one repo at a time, since each fans out its
own reviewer fleet; run at most 2 CPU-heavy `check` runs at once. `--release-as` sets the version bump (default: the
skill's "Version scheme", applied as in `/lt-dev:publish` "Choosing the version": MINOR for what consumers have to act on,
PATCH for what they can adopt as is, dependency-only changes included unless they ask something of consumers; a library's
MAJOR only with its core package).

A maintainer agent's final message is its report, not proof that the task is done. Compare it against the task given; when items are still open and no blocker is named, resume the same agent via `SendMessage` to its agent id, naming the open items. After two or three continuations on the same task, stop and report the gap instead.

**Release gate per repo (skill rule "No change → no release"):** Skip a repo as
"already current — no release" only when truly nothing has changed in it (clean
working tree and no commits since the last released version). Never mint a
version without any change. Every real repo change (dependencies, code,
scripts, lockfile, tooling pins) justifies a new version, except in
the starters: a starter's version moves only with its library's version, so
without a new library version this round its changes are committed and pushed
with `version` unchanged, no release and no tag (skill, "Version scheme").

### Phase 2 — npm propagation

Poll the version-specific endpoint `https://registry.npmjs.org/<pkg>/<version>` until it answers 200
(30 s interval, 15 min timeout; `npm view` reads a cache that lags minutes behind, see the skill) for
`@lenne.tech/nuxt-extensions`, `@lenne.tech/ng-base` (version without the tag's `v`),
`@lenne.tech/nest-server` and `@lenne.tech/cli`.
On timeout, check `gh run list --workflow publish.yml` and fix the action
failure (re-run). Do not stack a new tag on top.

### Phase 3 — Wave 2 (nuxt-base-starter ∥ ng-base-starter ∥ nest-server-starter)

Follow the skill recipe: raise the dependency version (ng-base-starter pins `@lenne.tech/ng-base`
exactly), run `pnpm run update` plus the migration guides (nest-server-starter), run the maintenance
agent, run `check` (nuxt-base-starter twice, repo root and template; ng-base-starter once, it is flat),
pass the review gate as in Phase 1, set the starter's `version` to the library version it now pins
exactly (lock-step for all three starters), follow the commit convention, release.

Then run the nuxt-base-components check from the skill's recipes against the nuxt-base-starter
this round released, in every round: maintenance moves the Nuxt, Nuxt UI, Tailwind and Vue versions
and the lint toolchain that nuxt-base-components has to follow. A red gate is fixed in
nuxt-base-components, passes the review gate (`--base=origin/main`, the repo has no tags) and is
pushed to `main` before Phase 4 clones anything. There is no release. Note the two `main` commits the
green check ran against (nuxt-base-starter, nuxt-base-components) for Phase 4.

### Phase 4 — Release gate: smoke test

Run `/lt-dev:fullstack:smoke-test` (via the `Skill` tool: `lt-dev:fullstack:smoke-test`) with `--rounds=<--smoke-rounds>` (default 1)
and `--components-checked=<starter-sha>:<components-sha>` from Phase 3, so the smoke test does not repeat that check
on the same commits (a second run within the hour exceeds GitHub's API limit; the recipe explains it),
to completion. The test clones the freshly released states from GitHub, so it
validates exactly what customers get. Its default run covers both frontend lines,
a Nuxt and an Angular project, each with nest-server, so the gate is the same
whichever repos the round released.

### Phase 5 — Findings → patch releases (loop)

Fix each smoke-test finding in the base repo that **caused** it, never only in
the throwaway project. Release it as a patch using the repo recipe, after the
review gate (Phase 1), wait for npm
propagation and repeat the smoke-test phase until no findings remain (at most 3
iterations, then report the open items), with the same `--components-checked` (the smoke test runs the check again
only where one of the two repos moved). A repeat narrows to `--frontend=nuxt` or
`--frontend=angular` when every fix of the iteration sits in that frontend line
(nuxt-extensions and nuxt-base-starter, or ng-base and ng-base-starter); a fix
anywhere else repeats both. A fix in a starter passes the
same review gate but gets no patch release: a starter's version moves only with
its library's version, so it is committed and pushed with `version` unchanged, no
bump and no tag (skill, "Version scheme"), and the push is what the next smoke round clones. A fix
in nuxt-base-components goes the same way; that repo has no version at all.

### Phase 6 — Cleanliness + report

- Verify the smoke-test cleanup (stage URLs offline, GitLab repo gone,
  TurboOps project gone, local registry/Caddy empty, project folder deleted).
- List policy leftovers (a DB drop that a hook policy blocks) as manual
  one-liners. Do not work around them. Server volumes are not a leftover: they
  are deleted through the TurboOps MCP, as smoke-test Phase 7 describes.
- No maintenance leftovers: no stashes, no work branches, no half-finished
  releases (every tag has its npm version).
- Final report: per repo old→new version, release links, the nuxt-base-components check (gates,
  completeness, pushed commit), smoke-test result, findings + fixes, open manual items.

## Flags

- `--only=<repos>` — subset of repos. Dependency rules stay active: a starter
  pulls in its npm package as a prerequisite.
- `--skip-smoke-test` — maintenance and releases only (e.g. a pure security fix).
- `--smoke-rounds=<n>` — MR rounds in the smoke test (default 1).
- `--release-as=patch|minor|major` — force the version bump instead of deriving it. Never applies to the
  starters; `major` only where the skill's "Version scheme" allows one.
- `--dry-run` — analyse and print the plan only; no writes, no releases.

## Related

- Skill `maintaining-lt-stack` — **load first**; all recipes and pitfalls.
- `/lt-dev:fullstack:smoke-test` — the release gate (Phase 4).
- `/lt-dev:maintenance:maintain` — single-repo maintenance.
- Agent `lt-dev:npm-package-maintainer` — dependency work per repo.
