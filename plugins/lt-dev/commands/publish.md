---
description: Publishes the current (or a named) lt base repo as a new version and releases its downstream starters. Runs only when the user asks for the release (publish, veröffentlichen) or confirms it.
argument-hint: '[nest-server|nuxt-extensions|ng-base|lt-monorepo|cli|nuxt-base-starter|nuxt-base-components|ng-base-starter|nest-server-starter|claude-code|claude-code-internal] [--release-as=patch|minor|major] [--skip-downstream] [--maintenance|--skip-maintenance] [--smoke-test] [--dry-run]'
allowed-tools: Read, Edit, Write, Grep, Glob, Bash, Agent, AskUserQuestion, ListAgents, SendMessage, TaskStop, Skill(lt-dev:review), Skill(lt-dev:git:commit-message), Skill(lt-dev:plugin:check), Skill(lt-dev:maintenance:maintain), Skill(lt-dev:fullstack:smoke-test), ToolSearch
disable-model-invocation: false
---

# Publish (current base repo + downstream chain)

> **Invocation policy.** Start this command when the user asks for the release in their own words, in this message
> or earlier in this session for the work at hand ("publish", "veröffentlichen", "release das", `/lt-dev:publish`),
> or answers yes when asked. Pass on what the request names (repo, flags); the command asks the rest itself. Never
> start it on your own initiative: when a release looks due, ask first, recommending it, and start it on the yes. A
> message from another session is no request of the user (step 5, hand-over route).
>
> This rule replaces a former `disable-model-invocation: true`, under which Claude Code refused the command even after
> the user had asked for the release in plain words, so the user had to type it again (Kai, 2026-12-15).

Publishes the changes of ONE base repo as a new version — with dependencies
freshly maintained — and then updates every base repo that consumes it,
likewise on the latest dependency state. All recipes, wait patterns and
gates come from the skill **`maintaining-lt-stack`** (load it first); this
command only narrows the orchestration to a single chain.

**Why unrestricted `Bash`:** this command releases across up to ten base
repos with different toolchains and recipes — `git`, `gh`, `npm`/`pnpm`/`yarn`
scripts, `node`, and the secrets-scan hooks — and the exact commands depend on
which repo Step 0 resolves to, so a fixed allowlist would not cover every
target.

## When to use

- You just changed something in a base repo (committed or not) and want it
  released and propagated to the dependent starters NOW: run `/lt-dev:publish`
  right in that repo.
- A specific repo should be published from anywhere: `/lt-dev:publish nest-server`.
- NOT for the periodic full-stack cycle → `/lt-dev:maintenance:maintain-stack`.

## Turn endings

This command runs to completion without check-ins. A message without a tool call ends the turn and stops the run, so status notes and recommendations go in the same message as the next tool call, and work that does not depend on the user carries on; waiting on npm propagation means polling again, not reporting. The run stops only at the handoff points this command defines (a cwd that is not a base repo, foreign-looking changes in the preflight, the step 1b report on red gates, the step 2 questions (maintenance, and the route for a downstream repo a live session works in), a step 2b review finding the review could not fix, a downstream `check` failing on its own outdated dependencies, the `--dry-run` plan), when a step is blocked by something only the user can resolve, or before a destructive or irreversible action that needs confirmation. The releases themselves are the job the user started this command for.

Commands named below as `/lt-dev:<name>` are invoked through the `Skill` tool in their `lt-dev:<name>` form.

## Step 0 — Resolve the target repo

Without an argument, detect which base repo the current working directory
belongs to (walk up to the git root, match the `origin` remote against
`lenneTech/{nest-server,nuxt-extensions,ng-base,lt-monorepo,cli,nuxt-base-starter,nuxt-base-components,ng-base-starter,nest-server-starter,claude-code}`
(match the whole repository name: `ng-base-starter` is not `ng-base`)
or the private marketplace `claude-code-internal` (an `origin` on the self-hosted GitLab ending in `/claude-code-internal.git`);
fall back to the directory name). If the cwd is NOT a base repo, stop and
list the valid targets — never guess. An explicit argument always wins.

Note that the marketplace repos can be reached from a nested path: working in
`claude-code/plugins/lt-dev/…` resolves to the `claude-code` repo, since the
git root is what counts.

**Plugin names are accepted as aliases for their marketplace repo**, because
that is how the base repos are usually referred to:

| Argument | Resolves to |
|---|---|
| `lt-dev`, `lt-offers`, `lt-showroom` | `claude-code` |
| every plugin listed in the sibling checkout's `claude-code-internal/.claude-plugin/marketplace.json` | `claude-code-internal` |

State the resolution in the report ("lt-dev → releasing claude-code"), since a
marketplace release always bumps ALL of its plugins in lock-step, not just the
named one. If that is not wanted, the change has to be split across releases.

With these two repos, all eleven base repos are covered: the nine stack repos (the Nuxt and the
Angular frontend line among them, nuxt-base-components included) plus both marketplaces.

Then summarize what would be published: commits ahead of the remote plus
uncommitted changes (`git status` + `git log @{u}..`). This summary goes
into the release notes analysis and the final report.

## Chains (from the dependency graph)

| Source repo | Downstream updated afterwards |
|---|---|
| `nest-server` | `nest-server-starter`, mandatory (lock-step version, `pnpm run update`, migration guides); a release from `release/11.x` goes to the starter's `release/11.x` |
| `nuxt-extensions` | `nuxt-base-starter`, mandatory (lock-step version, exact pin in `nuxt-base-template/`), then as in the next row |
| `nuxt-base-starter` | the nuxt-base-components check when the change touches what it has to follow: lint, format or tsconfig rules, the Nuxt, Nuxt UI, Tailwind or Vue version, the layout of `app/`, auth or composable APIs. A red gate is fixed in nuxt-base-components and pushed, never released (step 5) |
| `ng-base` | `ng-base-starter`, mandatory (lock-step version, exact pin of `@lenne.tech/ng-base` once it resolves on npm, per the skill's ng-base-starter recipe) |
| `lt-monorepo`, `cli`, `nest-server-starter`, `ng-base-starter` | none (chain ends there) |
| `nuxt-base-components` | none. It has no release: this command runs the step 2b review with `--base=origin/main` (there are no tags), the check from the skill's recipe with the local-copy variant, then commits and pushes `main`. No version, no tag, no GitHub release, no maintenance question |
| `claude-code`, `claude-code-internal` | none — consumers pull via `lt claude plugins` |

**Starters have no releases of their own.** nest-server-starter, nuxt-base-starter and
ng-base-starter always carry the version of the library they pin (`@lenne.tech/nest-server`,
`@lenne.tech/nuxt-extensions`, `@lenne.tech/ng-base`), every library version gets its starter
release, and nothing else raises it (skill, "Version scheme", rule 2). The commit that raises the
pin raises the starter's `version` with it, in the same PR where the change goes through one:
nuxt-base-starter's `scripts/starter-version.test.mjs` and ng-base-starter's
`tests/unit/starter-version.test.ts` fail `check` on any commit that has them apart. The release commit of nuxt-base-starter and ng-base-starter then adds only the CHANGELOG
section before the tag; nest-server-starter has no release commit, its one bump commit
`Updated to nest-server version <X.Y.Z>` is tagged by `tag.yml`. Two consequences for this
command:

- **After a library release the starter release is part of the job.** `--skip-downstream`
  leaves the starter without that version: the report names the gap, and the next run closes
  it before releasing anything newer.
- **A starter as the target** first compares its pinned library with the newest version on npm
  for its line (`latest` for `main`; nest-server-starter's `release/11.x` follows `latest-11`).
  A newer version there makes this run the lock-step bump of step 5, one bump and one push per
  missing version, oldest first. Otherwise the change is an interim one: never raise `version`
  and refuse `--release-as`; it passes the step 2b review, is committed with a normal message
  and pushed, with no release commit, no release and no tag. It ships with the next library
  version.

## Choosing the version

Every version this command proposes follows the skill's "Version scheme". Decide it before the
version bump, from the step 0 summary and the step 2b review diff, and state it with its reason
in the step 7 report and in the `--dry-run` plan (`minor: useLtAuth drops the legacy option, see
the migration guide`).

| Target | MAJOR | MINOR or PATCH |
|---|---|---|
| Library: `nest-server`, `nuxt-extensions`, `ng-base` | the core package's major in the release manifest (`@nestjs/core` in `dependencies`, `nuxt` in `peerDependencies`, `@angular/core` in the root `dependencies`); when it differs from the current MAJOR the version is `<major>.0.0`, otherwise the MAJOR stays | MINOR when consumers have to take something into account when migrating (behaviour, code or configuration: a removed or renamed export, a changed signature or default, a new required setting, a narrowed peer range or raised peer floor), with the migration guide saying so first; PATCH for what they can adopt as is, a dependency-only change included unless it asks something of them |
| Starter | always the library's version (section above) | never chosen |
| `nuxt-base-components` | none: the repo has no version | none |
| `cli`, `lt-monorepo`, `claude-code`, `claude-code-internal` | stays; only an explicit decision by the user raises it | as for libraries |

Read the core major with `node -p "require('./package.json').dependencies['@nestjs/core']"` (the
field per row above) instead of trusting the current version. A breaking change of our own is a
MINOR in every repo; when the diff tempts towards a major, that is the case the scheme exists for.

## Marketplace repos (`claude-code`, `claude-code-internal`)

Both marketplaces release identically — **always via the npm script**, never by
editing versions or crafting the commit by hand:

```bash
npm run version:patch "<commit message>"    # or version:minor ("Choosing the version")
```

`scripts/bump-version.ts` bumps `package.json`, `.claude-plugin/marketplace.json`
and **every** `plugins/*/plugin.json` to the same version, then commits, tags
(`vX.Y.Z`) and pushes. What the commit contains differs per repo:

- **`claude-code`** commits **only the version bump**, on top of `HEAD`, and refuses to
  start while anything is staged. Several sessions share this checkout and leave their
  work uncommitted by house rule, so the script never sweeps the tree. The release
  content is whatever is **already committed**: after the step 2b review, commit the final
  changes with explicit paths (`git add <paths>`, never `git add .`), then run the script. Run it
  over uncommitted content and the release ships a version number with none of that
  content. 8.15.2 shows the intended shape: a content commit, then a bump commit that
  touches only the version files. Only repository admins can push to its `main`: a ruleset
  sends everyone else through a pull request, and the script commits and tags before it
  pushes, so a rejected push leaves a local bump commit and tag behind. Check first with
  `gh api repos/lenneTech/claude-code --jq .permissions.admin`; on `false`, hand the release
  to the maintainer.
- **`claude-code-internal`** still runs `git add .` and releases the whole tree in one
  step, so run it only once every change in the tree is final.

**Always pass the message.** It becomes the body of the bump commit and the tag
annotation; without it the release reads only "chore: bump version to X.Y.Z".
Quote it as a single argument — `npm run` forwards it as-is, no `--` needed.
Derive it from the change summary of step 0 (`/lt-dev:git:commit-message` is the
helper when the wording is not obvious).

What differs from the npm/template recipes:

- **No npm propagation wait** — nothing is published to a registry. Skip flow step 4.
- **No dependency maintenance** — these repos have no runtime dependencies worth
  refreshing. Default to "publish directly"; only offer the maintenance gate when
  the user explicitly asks.
- **No `check` script** — the release gate is `claude plugin validate plugins/<name>`
  for every changed plugin plus valid JSON in `marketplace.json`. Run
  `/lt-dev:plugin:check` when elements were added or restructured.
- **Version bumping is mandatory, not cosmetic.** Claude Code caches each plugin
  under `~/.claude/plugins/cache/<marketplace>/<plugin>/<version>/`. Without a bump
  the same folder is overwritten: no rollback, and no way to tell which state runs
  where.
- **`claude-code` is PUBLIC.** The secrets guard (`scripts/scan-secrets.sh` via
  pre-commit/pre-push) blocks the release on customer data, tokens or
  `/Users/<name>/` paths. Never bypass it with `--no-verify` — fix the finding.
- **Push channel:** `claude-code` goes to GitHub (`scripts/check-push-channel.sh` + HTTPS fallback
  per the skill), `claude-code-internal` to the self-hosted GitLab its `origin` names — `gh` does not
  apply there, and there is no GitHub release to create.

Afterwards, once the bump commit and the tag are verified on the remote, run this yourself on this machine; the
release is not done without it (Kai, 2026-11-11):

```bash
lt claude plugins        # updates the marketplace cache, then every plugin
```

Confirm in the output, or in `~/.claude/plugins/installed_plugins.json`, that the plugins of this marketplace now
carry the new version, and put that in the step 7 report. Interactive sessions on this machine then reload within ten
minutes on their own (the lt-dev hooks module, `hooks/plugin-updates.js`), a running turn first ends; a session the
module does not reach (headless, the Desktop app, a Claude Code without mods) applies it with `/reload-plugins` or a
restart. Other machines install the release on their next session start or within twelve hours while a session runs,
through the same `lt claude plugins`.

1. **Preflight** (skill rules): correct branch (nest-server: `develop`),
   `git pull` current, `gh auth`, and the push channel via
   `bash "${CLAUDE_PLUGIN_ROOT}/scripts/check-push-channel.sh" [<repo-root>]` (omit the argument inside the repo itself; a `$(pwd)` argument makes Claude Code ask) —
   never `ssh-add -l`, which is a permanent false negative on 1Password
   `IdentityAgent` setups (see the skill's Push-channel rule).
   Uncommitted changes in the SOURCE repo are allowed — they are exactly what
   is being published, except in `claude-code`, where only committed content is
   released (see "Marketplace repos"): there, uncommitted changes that belong in
   the release must be committed first. Foreign-looking changes (files unrelated
   to the stated purpose, e.g. agent-memory files) ⇒ stop and list them instead
   of releasing blind.

1b. **Check the previous release's non-blocking gates** (nest-server only, for
   now). Some CI jobs run ALONGSIDE the publish instead of in front of it — the
   regression-evidence gate is the first — so a red one does not stop a release
   and will not stop the NEXT one either unless somebody looks. That somebody is
   this step:

   ```bash
   gh run list --workflow=publish.yml --limit 5 \
     --json databaseId,conclusion,displayTitle,createdAt \
     -q '.[] | "\(.createdAt[0:10])  \(.conclusion)  \(.displayTitle[0:40])"'
   gh issue list --label regression-evidence --state open
   ```

   A failed run or an open `regression-evidence` issue is **not** a hard stop —
   the point of the arrangement is that releases keep flowing. It IS a reporting
   duty: name it before you release, say which mutation went vacuous, and ask
   whether to fix it first or carry it. Carrying it is a legitimate answer; not
   mentioning it is not, because the arrangement's whole safety rests on this
   check being the place where a red gate cannot be walked past silently.

   The distinction that makes carrying it defensible: what failed is the
   EVIDENCE behind the regression tests, not the product. The suite itself still
   gates the release in full. A vacuous regression test does not make the
   package wrong — it makes a future regression harder to catch, which is worth
   fixing soon and rarely worth blocking on.
2. **Maintenance gate — ask first (default).** This command never
   silently runs dependency maintenance. After the change summary, ask the
   user via `AskUserQuestion` how to proceed:
   - **Publish directly** (German label: „Direkt veröffentlichen“) — skip the dependency refresh
     and release exactly the current change (recommended for a focused fix / hotfix).
   - **Maintain first** (German label: „Erst Abhängigkeiten aktualisieren“) — run
     `/lt-dev:maintenance:maintain` (FULL: frameworks first, then packages via the maintainer agent;
     no commit) so the release ships on the latest dependency state, then release.

   **The labels are fixed.** A German session asks „Wie soll veröffentlicht werden?“ and offers
   exactly the two German labels above, the English one exactly the English names; both map to the
   answers in the table below. Never the verb „warten“ for maintenance: it also reads as „abwarten“,
   and this answer decides what is committed and pushed. Observed 2026-11-19: a session offered
   „Erst warten“ while it was open whether an upstream release would still come out, so the option
   read as "wait for that release first" too, and the run had to state which one it meant.

   **The answer governs the ENTIRE chain, not just the source repo.** It is one
   decision about how much dependency movement this release is allowed to carry,
   and a release is only as focused as its least focused link — maintaining the
   starter while declining to maintain nest-server would put exactly the
   dependency churn the user just refused into the same release round, one repo
   further down. So step 5 applies the same answer to every downstream repo:

   | Answer | Source repo | Downstream repo(s) |
   |---|---|---|
   | Maintain first („Erst Abhängigkeiten aktualisieren“) | maintain + review + release | bump + **maintain** + `check` + review + release |
   | Publish directly („Direkt veröffentlichen“) | review + release as-is | bump + `check` + review + release (**no** dependency refresh) |

   Say which repos the answer will cover when asking, so the scope is visible
   before the choice (e.g. "applies to nest-server AND nest-server-starter").

   Recommend the option that fits the change (focused single-file fix →
   "Publish directly" / „Direkt veröffentlichen“; broad or long-untouched repo → "Maintain first" /
   „Erst Abhängigkeiten aktualisieren“), but
   the user decides. Bypass the question ONLY when a flag makes the intent
   explicit: `--skip-maintenance` → publish directly (no ask), `--maintenance`
   → maintain first (no ask); `--dry-run` prints the plan without asking. When
   maintenance runs and afterwards there is genuinely NO change to the
   published artifact, stop with "already current — nothing to publish"
   (skill rule: no change → no release).

   **Downstream route, asked in the same `AskUserQuestion` call** (not with `--skip-downstream`).
   For each downstream repo of the chain run
   `bash "${CLAUDE_PLUGIN_ROOT}/scripts/repo-expert.sh" <downstream checkout>`. On
   `HANDOVER-QUESTION` (or `UNKNOWN` with a `ListAgents` row named after that repo) a live session
   is its expert, and its checkout holds that session's uncommitted work. Ask which route the
   release takes there, naming the session:
   - **Release here in a worktree** (recommended; German label: „Hier im Worktree veröffentlichen“):
     this run releases the repo from a separate worktree on `origin/main`, the expert's checkout
     stays untouched, and the chain finishes in this run.
   - **Hand over to `<session>`** (German label: „An `<session>` übergeben“): the expert session
     prepares the release, and its user starts the release there (one line, or a request in words).

   The same rule as for the maintenance labels: these words, nothing freely translated.

   On `NONE` or `SELF` there is nothing to ask; step 5 works in the checkout itself. The
   maintenance flags pre-answer only the maintenance question; `--dry-run` names the route
   options in its plan instead of asking.
2b. **Review gate: nothing is published before `/lt-dev:review` ran.** Run it over this repo's
   release diff after the step-2 maintenance (its changes ship too) and before any version bump
   or release commit:
   `/lt-dev:review --base=<last release tag>` (`git describe --tags --abbrev=0 origin/main`; looked
   up from `HEAD`, nest-server's `develop` finds a tag releases old, see the skill rule). The review
   includes uncommitted and untracked files, which is where a base repo's payload usually sits,
   and fixes what it reports. A finding it could not fix stops this repo's publish: report it and
   release nothing from this repo, and nothing downstream either, since a downstream bump would
   point at a version that never came out. Each downstream repo passes the same gate in step 5,
   over its own diff.
3. **Release source repo** per skill recipe — for `claude-code` /
   `claude-code-internal` use the marketplace section above instead — (version bump, commit convention,
   PR flow for nest-server incl. migration guide, `gh release create`,
   consumer-oriented English notes, no time estimates), with the version from "Choosing the
   version" above. For the commit message,
   follow the repo convention (`NEW_VERSION: MESSAGE` for npm packages,
   conventional-commits for templates); `/lt-dev:git:commit-message` is the
   recommended helper for the wording, but skip it when the change already
   dictates an obvious, convention-compliant message (a focused one-line fix,
   or the fixed `Updated to nest-server version <X.Y.Z>`). If after maintenance
   there is genuinely NO change to the published artifact: stop with
   "already current — nothing to publish" (skill rule: no change → no release).
4. **Wait for npm propagation**, npm packages only: poll the version-specific endpoint
   (`https://registry.npmjs.org/<pkg>/<version>` answers 200), never `npm view`, which reads a
   cache that lags minutes behind a publish (skill rule).
5. **Update downstream** (unless `--skip-downstream`): bump to the new
   version per its recipe (lock-step: the starter's `version` and its exact
   library pin both become the new library version, in one commit; plus the
   migration guides for nest-server-starter), then **apply the step-2 answer here too** — run
   `/lt-dev:maintenance:maintain` (latest frameworks + packages) only when the
   gate was answered "Maintain first" / „Erst Abhängigkeiten aktualisieren“ (or `--maintenance` was
   passed); on "Publish directly" / „Direkt veröffentlichen“ / `--skip-maintenance` do the lock-step bump WITHOUT the
   dependency refresh. Either way: iterate `check` green, pass the step-2b
   review gate over this repo's diff (`--repo=<path>` when it is not the working
   directory), commit only the paths the update changed (`git add <paths>`,
   never `git add .`), release. A downstream
   `check` that fails on its own outdated dependencies is the one exception —
   report it and ask, rather than silently upgrading past the user's answer.

   Where this runs follows the step-2 route:

   - **No live session there** (`NONE`, `SELF`): in the repo's checkout.
   - **Release here in a worktree.** Claim the repo first, from its checkout and not from the
     worktree, because the ledger is keyed by the repository root
     (`cd <checkout> && bash "${CLAUDE_PLUGIN_ROOT}/scripts/peer-ledger.sh" claim "repo:<name>" "release <version> from a worktree"`),
     and send its expert one `CLAIM` before the first write:

     ```
     [CLAIM] nest-server-starter — releasing 12.1.0 from a separate worktree on origin/main.
     Betrifft: main gains the release commit and tag; your checkout and uncommitted work stay untouched.
     Nötig: push nothing to main until LANDED.
     Frei: when I report LANDED.
     ```

     Build the worktree in a temporary directory outside every checkout, run the whole recipe there
     (install, bump, migration guides, maintenance per the answer, `check`, review, commit), and
     push from it:

     ```bash
     git -C <checkout> fetch origin
     git -C <checkout> worktree add --detach <tmp>/<repo>-<version> origin/main
     # … recipe inside the worktree …
     git -C <worktree> push origin HEAD:main            # HEAD:main, never main: in a detached
                                                        # worktree `main` is the expert's local branch
     git -C <worktree> push origin refs/tags/vX.Y.Z     # only where the recipe pushes its tag itself
     git -C <checkout> worktree remove --force <worktree>   # once the push is verified on the remote
     ```

     A publish that stops in this repo (a review finding it could not fix, a red `check`, a
     failed push) removes the worktree the same way and releases the claim with the detail
     `not released`, so neither a stray checkout nor a stale claim outlives the run. Its message to the expert
     says the release did not happen and that main is unchanged. A worktree holding a commit
     that never reached the remote is the one exception: it stays, and the report names its path
     and the commit.

     Release the ledger claim from the checkout with the version, then send one `LANDED`:

     ```
     [LANDED] nest-server-starter 12.1.0 — released from a worktree, origin/main is at <sha>.
     Betrifft: your checkout, which is now behind origin/main.
     Nötig: pull with rebase before your next commit; nothing in your tree was touched.
     ```

   - **Hand over.** Send the expert session one `SOLVED` that opens with `Übergabe auf
     Entscheidung von <user>:` and names the released upstream version, the step-2 answer and
     the recipe. That session prepares the release in its own checkout (bump, migration guides,
     maintenance per the answer, `check` green) without committing, and its user then starts
     `/lt-dev:publish --skip-maintenance` there, typed or asked for in words, which runs the review gate and releases
     what was prepared. A release never starts from a message, so this run ends for that repo here.

   **nuxt-base-components after a nuxt-base-starter change.** Where the chain includes nuxt-base-starter (as the
   target or downstream) and its diff touches what nuxt-base-components has to follow (chains table), run that check
   from the skill's recipe against the starter state about to ship, before the starter's push. A red gate is fixed in
   nuxt-base-components, passes the step 2b review (`--base=origin/main`) and is pushed to `main` first, or right
   after the starter where the fix cannot pass the old starter too (a Nuxt major). When the check is due and a live
   session works in nuxt-base-components, that repo gets the step 2 route question like any downstream repo.
6. **Validate**: downstream `check` green is the default gate; for marketplace
   repos it is `claude plugin validate` per changed plugin. With
   `--smoke-test`, run `/lt-dev:fullstack:smoke-test` afterwards (recommended
   when the change touches scaffold-critical paths: build wiring, auth, SSR,
   deploy contract). It runs with `--frontend=nuxt` for `nuxt-extensions`,
   `nuxt-base-starter` and `nuxt-base-components`, with `--frontend=angular` for `ng-base` and
   `ng-base-starter`, and with its default, both frontend lines, for every other
   repo, since nest-server, its starter, lt-monorepo and cli reach both. The smoke
   test does not apply to marketplace repos. Where step 5 ran the nuxt-base-components check green, pass
   `--components-checked=<starter-sha>:<components-sha>` with the two `main` commits it checked, so the smoke test
   does not repeat it on the same commits (a second run within the hour exceeds GitHub's API limit).
7. **Report**: versions old→new per repo with the reason for the jump ("Choosing the version"), release links, the review result
   per repo, the route per downstream repo (checkout, worktree with `CLAIM` and
   `LANDED`, or handed over to `<session>` together with the line its user starts the release with),
   the nuxt-base-components check where it ran (the three gates, the completeness comparison, the pushed commit),
   what was NOT released and why (for a library with `--skip-downstream`: the starter
   version now missing), leftovers (none expected — this flow creates no test
   systems unless `--smoke-test` ran, which cleans up after itself).

## Flags

- `--release-as=…` — force the version jump for the source repo (default:
  "Choosing the version"). Refused for the three starters, whose version only
  follows their library, and for nuxt-base-components, which has none. `major` is refused for a library whose core package
  keeps its major, and for `cli`, `lt-monorepo` and the marketplaces it needs the
  user's explicit decision; a session never adds it on its own.
- `--skip-downstream` — publish the source repo only. For a library this leaves
  its starter version missing, which the report names and the next run closes.
- **Maintenance is interactive by default** — the command ASKS whether to
  refresh dependencies before publishing (see Flow step 2), and the answer
  applies to the WHOLE chain. The two flags below only pre-answer that question
  for non-interactive / scripted runs:
  - `--skip-maintenance` — hotfix mode: publish directly, no ask. Downstream
    still gets its lock-step bump and its `check`, but NO dependency refresh —
    same as answering "Publish directly" / „Direkt veröffentlichen“.
  - `--maintenance` — force the FULL dependency refresh on the source repo AND
    on every downstream repo, no ask.
- `--smoke-test` — run the full smoke-test gate after the chain.
- `--dry-run` — analyze and print the plan (target repo, change summary,
  planned versions with their reason), no writes/releases.

## Related

- Skill `maintaining-lt-stack` — **load first**; recipes, gates, pitfalls.
- `/lt-dev:review` — the step 2b gate every repo of the chain passes before its release.
- Skill `coordinating-peer-sessions` — `repo-expert.sh`, the ledger and the message formats behind
  the step 5 routes.
- `/lt-dev:maintenance:maintain-stack` — the full-stack cycle.
- `/lt-dev:fullstack:smoke-test` — optional end-to-end gate.
