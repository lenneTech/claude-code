# lt-dev Plugin

lenne.Tech Development Skills, Commands and Hooks for Claude Code - Frontend (Nuxt 4 or Angular 22), Backend (NestJS), TDD and CLI Tools.

## Installation

```bash
/plugin marketplace add lenneTech/claude-code
/plugin install lt-dev@lenne-tech
```

## Recommended Plugins

These plugins enhance the experience when working with this plugin:

| Plugin | Marketplace | Purpose | Install Command |
|--------|-------------|---------|-----------------|
| `typescript-lsp` | claude-plugins-official | TypeScript language server for better code intelligence (optional) | `claude plugin install typescript-lsp@claude-plugins-official` |
| `figma` | claude-plugins-official | Required companion for the Figma commands (`/lt-dev:frontend:figma-init`, `/lt-dev:frontend:figma-research`, `/lt-dev:frontend:figma-to-code`) and the `--figma=<url>` flag of `take-ticket` / `ticket-cycle`; everything else works without it | `claude plugin install figma@claude-plugins-official` |

## Features

- **Backend Development**: NestJS with @lenne.tech/nest-server (supports both npm-mode and vendored-mode projects — see below)
- **Frontend Development**: Nuxt 4 with Nuxt UI, or Angular 22 with `@lenne.tech/ng-base` (skill `developing-lt-angular-frontend`). Nuxt stays the default; reviewers, agents and commands tell the two apart through `scripts/detect-frontend.sh` and keep the Nuxt path unchanged
- **Vendored Angular core**: `/lt-dev:frontend:update-ng-base-core` syncs a vendored ng-base core (`src/core/`) from upstream, `/lt-dev:frontend:contribute-ng-base-core` prepares local core changes as a draft PR (skill `ng-base-core-vendoring`)
- **TDD Workflows**: Test-Driven Development with story-based implementation
- **Nest-Server Updates**: Automated migration guides and stepwise upgrades (auto-delegates to `nest-server-core-updater` in vendored projects)
- **Fullstack Updates**: Synchronize projects with latest starter templates
- **CLI Tools**: lenne.Tech CLI integration
- **Git Workflows**: Commit messages, MR descriptions, branch rebasing
- **Code Review**: Nine review domains in parallel, filtered to proven Critical/High defects in what the diff actually changed, then fixed automatically. Everything below that bar is dropped rather than deferred, so one finished ticket does not leave ten follow-ups behind it — and a review that finds nothing ends clean
- **Runnability Gate**: `/lt-dev:check` runs the project's `check` script with iterate-until-green auto-fix and mandatory audit-finding fix escalation (also integrated into review + rebase workflows)
- **Linear Integration**: Issue management and story creation
- **Docker**: Development and production setup generation
- **Package Maintenance**: npm dependency management and security audits
- **Frontend Security**: OWASP-based security auditing (XSS, CSRF, CSP)
- **Agent Teams**: Parallel workflow coordination for complex tasks
- **Plugin Development**: Claude Code plugin best practices and validation
- **Framework Contribution**: Local `pnpm link` workflow for modifying `@lenne.tech/nest-server` / `@lenne.tech/nuxt-extensions` / `@lenne.tech/ng-base` (there via an injected file dependency) and validating changes from a starter
- **Dev Server Lifecycle**: Enforced `run_in_background` / stop-by-PID contract to prevent orphaned processes across TDD, framework linking, and MCP-driven debugging
- **Alignment before code**: A grilling loop that looks facts up in the codebase rather than asking, works every open decision through a brief (current code, planned change, quoted sources, options with their impact, recommendation), implements what the ticket states as written, settles gaps the evidence makes unambiguous, and asks the developer about everything imprecise, contradictory, or unclear — wired into ticket creation, planning, and the implementation flow
- **Parallel sessions**: Coordination rules for several sessions working one project or the base repos at once. Linear and Git stay the claim protocol, `ListAgents` gives the live picture for free, and a cross-session message is spent only where it changes what the other session does next: a warning, a claim, a diagnosis worth handing over, or a question the peer answers cheaply
- **AI-proposed tickets stay distinguishable**: anything Claude suggests off its own initiative is searched against the existing backlog first, then filed into **Triage** with a `KI-Vorschlag` label and no assignee — so a human decides whether a machine's idea becomes work, and a near-duplicate extends the existing ticket instead of splitting the discussion
- **Linear comments a product owner can actually read**: the comment carries the plain-language summary and the complete test steps with links and example data; the technical detail moves into a Linear document attached to the ticket, which a later session reads back
- **Skills that trigger whatever the budget**: the skill listing every session sees is capped at 1% of the context window and shared by all installed plugins. lt-dev keeps its share small (slash-only commands, one-line descriptions for skills only commands load) and gates it in Plugin CI against `context-budget.json`; skills with distinctive vocabulary are also named by a keyword hook (`detect-skill-keywords.sh`), so they are found even when their description is dropped from the listing
- **Architecture decisions that are not undone by accident**: every repository keeps an ADR log (`docs/adr/`, one record per decision with its reason and evidence, versioned with the code, no secrets). Ticket runs, plans, reviews and the architect check each requirement and each of Claude's own proposals against it: a change the order explicitly designates is built with a superseding ADR and a note in the summary, the ticket and the MR; an implicit contradiction waits for the developer's explicit approval (parked under `--autopilot`). A missing log is reconstructed from docs, configs, code and git history, and new decisions with lasting consequences are recorded with the code. `/lt-dev:adr` sets it up, checks a ticket or plan, records a decision and lints the log (skill `maintaining-architecture-decisions`, agent `adr-maintainer`, helper `scripts/adr.mjs`)
- **Writing quality**: An `unslop` pass that strips AI tells from tickets, commit bodies, MR descriptions, docs, and customer copy, with a German pattern set (Nominalstil, Floskeln, Füllwörter, Gedankenstrich) on top of the English one

## Included

- **Skills** - Auto-detected contextual expertise (includes `cleaning-up-disk-space` for auditing and freeing disk space through deterministic scripts, `maintaining-ai-models` for keeping a project's LLM models available and measured, with a scheduled CI check, `grilling-decisions` for settling open decisions before implementation, `maintaining-architecture-decisions` for the ADR log every change is checked against, `running-check-script` for runnability validation, `managing-dev-servers` for dev-server lifecycle rules, `contributing-to-lt-framework` for pnpm link workflows, `coordinating-peer-sessions` for parallel sessions on one project, `writing-linear-comments` and `filing-ai-proposed-tickets` for what reaches a Linear ticket and in what shape, and `unslop` for cutting AI tells out of every text that reaches a human)
- **Agents** - Autonomous task execution
- **Commands** - User-triggered actions via `/lt-dev:<name>`; the ones other commands invoke stay model-invocable, and so do `/lt-dev:briefing`, `/lt-dev:publish`, `/lt-dev:ticket-batch`, `/lt-dev:maintenance:maintain-stack` and `/lt-dev:dev-review`, which Claude starts when you ask for them in your own words; the last four also on a yes to its question, never on its own initiative. Every other command runs only by slash and stays out of the skill listing
- **Hook scripts** on SessionStart, SubagentStart, PreToolUse, PostToolUse, PostToolUseFailure, UserPromptSubmit, StopFailure and SessionEnd - Automated project detection and validation
- **Hooks module** (`hooks/register.js`, a Claude Code mod from v2.1.287) - Keeps the lenne.Tech plugins current while sessions stay open: an interactive session starts `lt claude plugins` in the background when the last update on the machine is twelve hours old, and reloads its plugins on its own within ten minutes of a newer version being installed, once a running turn has ended. No model call and no token while nothing changes; a reload that would change plugin MCP servers is reported instead of forced. Tests: `claude plugin test` in `plugins/lt-dev`
- **Helper Scripts** - Plugin-local shell helpers under `plugins/lt-dev/scripts/` (e.g. `discover-check-scripts.sh` for monorepo-aware `check` discovery, `peer-ledger.sh` for cross-session claims and diagnoses, `change-provenance.sh` for attributing changes this session did not write, `repo-expert.sh` for whether a live session works in the repository a change belongs to and the handover is the user's question, `find-vault-logins.sh` for the 1Password test accounts of a deployed stage, returned as login name plus private link and never as a secret, `chrome-devtools-mcp-launcher.sh` as Chrome MCP wrapper, `context-budget.sh` for what the plugin adds to every session, `adr.mjs` for the ADR log: listing, numbering across branches, superseding, index and lint with a secret scan, `ai-models.mjs` for the AI model check: provider catalog, announced shutdowns, capability probes and benchmark summaries, runnable in CI without Claude, `check-runtime-images.mjs` for the Node, Bun or Deno version behind every image tag and digest, with Node and Bun checked against their security releases, end-of-life dates and known-exploited CVEs, which `/lt-dev:review` runs on every review, `check-page-speed.mjs` for whether a built app delivers HTML, JS and CSS compressed, plus Lighthouse as the median of three runs)
- **MCP servers** - Chrome DevTools, Linear and Nuxt UI (Figma via the official `figma` plugin as a companion)

## Chrome DevTools MCP — Canary auto-detection

The `chrome-devtools` MCP server is launched via `scripts/chrome-devtools-mcp-launcher.sh`. On macOS the launcher checks for Google Chrome Canary in `/Applications/`, `~/Applications/`, and via `mdfind` on the bundle identifier `com.google.Chrome.canary`. If Canary is present, it appends `--channel=canary` so the automated browser shows up with the yellow Canary icon in the window switcher and is clearly distinguishable from the developer's daily-driver Chrome. Without Canary (or on non-macOS systems) it starts stable Chrome with no extra flags. A globally installed `chrome-devtools-mcp` is used only when it is at the pinned version; any other version, or none, starts the pin through `npx`.

Override the auto-detection with the `CHROME_MCP_CHANNEL` environment variable:

```bash
CHROME_MCP_CHANNEL=stable claude   # force stable even if Canary is installed
CHROME_MCP_CHANNEL=canary claude   # force canary (only useful for testing the flag)
```

The server starts with the first browser call, not with the session: until then the launcher answers the handshake and the tool list from the server's last answers (`~/.cache/lt-dev/chrome-mcp/`) and needs about 3 MB instead of 140 MB per session. The first call takes about two seconds longer. `CHROME_MCP_LAZY=0` starts it at once.

chrome-devtools-mcp never closes its last page, so an `about:blank` window would stay open until the session ends. The PostToolUse hook `close-idle-chrome-mcp.sh` ends this session's automation Chrome, window included, as soon as a `close_page` leaves only `about:blank`; the next DevTools call starts a fresh one. It only touches Chrome on a temporary puppeteer profile below this session's own process, never another session's browser or the developer's profile. `CHROME_MCP_KEEP_BROWSER=1` keeps the browser open.

### Helper extensions in the developer's browser

The automated Chrome runs with a temporary profile and without extensions, which keeps walks reproducible and Lighthouse figures clean. Next to it, Claude may use two extensions in the developer's own browser, preferably in Canary: **Claude** (Claude in Chrome, connected with `/chrome`) for deployed stages and sign-ins the temporary profile lacks, batched actions and GIF recordings, and **1Password** to fill vault logins without a password ever reaching the transcript. When one is missing, Claude suggests it once with its install link. The rules are in the `validating-changes-in-browser` skill, section "Helper extensions in the developer's browser".

## Parallel sessions on one project

Claude Code sessions can list and message each other (v2.1.224+, on by default). The plugin uses that sparingly and in a fixed order.

**Cheapest channel first.** Linear stays the claim protocol for tickets and Git for branches, because both are free to read and stay true after a session ends. `ListAgents` adds who is alive right now. Only what none of those carry goes over a message, since a delivered message costs the receiving session a full prompt in the middle of its work.

**Seven occasions justify one.** Three protect a peer from doing the wrong thing (`LANDED`, `CLAIM`, `CONFLICT`), two save it work (`SOLVED`, `READY`), one asks it for something it answers cheaply (`ASK`), and one asks who wrote a change and what they were solving (`ORIGIN`). Progress reports, "I am finished", and anything readable in the repo are not on the list. The `coordinating-peer-sessions` skill holds the protocol; `take-ticket`, `ticket-cycle`, `review`, `git:ship`, `dev-submit`, `debug`, `running-check-script`, `contributing-to-lt-framework`, `maintaining-lt-stack`, `rebasing-branches`, and `validating-changes-in-browser` each apply it at the point where parallel work actually collides or actually helps.

**A diff says what changed, never why.** That gap is invisible while the session reading the diff is the session that wrote it, and three routine situations open it: base-repo work stays uncommitted by house rule, `/clear` drops a session's own memory while its files live on, and two sessions occasionally share a checkout. `scripts/change-provenance.sh` separates what this process wrote from what it found and names the live sessions that could explain the difference, so `review`, `git:ship`, `dev-submit`, `debug`, and `rebasing-branches` ask one targeted question instead of reviewing, committing, or resolving somebody else's work in progress as if it were their own. Reviewer sub-agents cannot reach a peer, so the orchestrator resolves it once and passes the answer down in every prompt.

**What has to outlive a session gets written down.** Messages are not history: a session starting later never learns what was sent before it existed, and a claim dies with the session that made it. `scripts/peer-ledger.sh` persists the two cases where that loss is expensive — open claims on cross-cutting work, and diagnoses worth keeping — per repository under `~/.claude/lt-dev/peer-ledger/`, never inside a project. A claim is bound to its session's process, so a crashed session's claim reads as stale and free to take instead of blocking the topic forever.

**`/lt-dev:peers` answers it on demand.** Live sessions, open claims, recorded diagnoses, and any foreign uncommitted changes in one read-only report. It sends nothing.

**A `SessionStart` hook says when it matters.** `detect-peer-sessions.sh` reports how many other sessions are live and how many of them sit in this repository, so coordination is a question only when there is something to coordinate with.

**Coordination is settled between sessions; decisions go to you.** Who takes which ticket, who fixes a shared finding, and who waits for whom are resolved session-to-session without a prompt. Scope, priority, risk, anything destructive, anything a permission prompt would cover, and a contested claim that one exchange did not settle always reach the user.

**`/lt-dev:briefing` says what is left for you.** It re-checks every open thread of the session against its source (git, pipelines, releases, tickets, peer sessions, asking a peer only what only it knows), finishes what Claude can still do on its own, and then lists in plain words the decisions that are yours and the tasks only you can do, each with a step-by-step guide and complete links. It also runs when you just ask "Was ist noch offen?".

**`/lt-dev:desktop-sessions` brings sessions back after an account switch.** Claude Desktop keeps its session list per Claude account, so switching accounts (a weekly limit is the usual reason) hides the previous account's sessions although their transcripts are shared. The command lists them with context (folder, last activity, what they were doing, PRs, sub-sessions), carries the ones you pick into the active account with their history, and reconnects a main session with its sub-sessions by message. A `SessionStart` hook (`detect-desktop-sessions.sh`) names such sessions once in a new Desktop session; outside Desktop, or without a second account, it ends in plain shell before any Node starts. On Windows the command prints the `claude --desktop --resume` line per session to run in PowerShell.

**One setup caveat.** With `crossSessionInbound` unset, Claude Code decides per message from both sessions' permission modes and delivers only when the two match (both bypassing prompts, or both prompting). Mixed in either direction means an approval dialog that expires after `dialogExpiry`, five minutes by default — which is exactly how coordination fails on unattended sessions. Matching permission modes is the fix. `crossSessionInbound: "accept"` in user settings (or via `/config` → "Messages from your other sessions") removes the classification; choose it only on a machine where you trust every session.

### Test queue (off by default)

Parallel sessions can run their large test suites one after another instead of all at once. `mkdir -p ~/.config/lt-dev && echo 1 > ~/.config/lt-dev/test-queue` switches it on; the number is how many may run at a time. The PreToolUse hook `queue-heavy-tests.sh` then puts a wait in front of `check`, `test`, `test:*`, Playwright, Vitest, Jest and `lt dev test` runs that name no single test file. A run that waited 15 minutes starts all the same, and a killed one frees its slot. With permission prompts, allow exactly `Bash(bash ~/.local/share/lt-dev/test-queue.sh acquire)` in addition to your test commands. `bash ~/.local/share/lt-dev/test-queue.sh status` shows who runs and who waits; `LT_TEST_QUEUE=0 <command>` skips the queue once. Loops and containers started another way are not covered.

## Unattended processing with /loop

```
/loop /lt-dev:ticket-cycle --autopilot --project=<Linear project> --team=<Linear team>
```

`--autopilot` runs the whole ticket cycle without a single question, so `/loop` (without an interval, self-paced)
works a project ticket by ticket while nobody is at the screen. Starting it is your standing approval for its
defaults: the decision round settles every open point by its recommendation and posts the decisions comment, the run
reviews, walks the browser, attaches the test package to the ticket as a document, auto-merges after a green pipeline
and verifies the dev deploy. Tickets of other repositories are skipped; a Blocked ticket is taken once its blockers
are Done, or merged into the base branch as Git shows.

`/loop` asks before it runs a command that brings its own tool grants. So that nobody has to be at the screen for that
question, allow the command once in your own settings: `"Skill(lt-dev:ticket-cycle)"` and `"Skill(lt-dev:ticket-cycle *)"`
under `permissions.allow`.

What no default can settle is **parked**: the work is pushed to its branch, the ticket gets a comment with the question
and Claude's recommendation, goes to Blocked and is assigned to you. A problem of the environment (expired access, a
dirty base branch, Docker or an MCP server down, or the same cause twice in a row) **halts** the loop instead of
parking ticket after ticket. Each run ends with an `AUTOPILOT-RESULT:` line; `AUTOPILOT: NOTHING-LEFT` and
`AUTOPILOT: HALT <reason>` end the loop. The full list of questions and their defaults is in
`commands/ticket-cycle.md` → "Autopilot". The autopilot never publishes content, never promotes `dev` into a higher
branch, never sets a ticket to Done, and never bypasses a hook or gate.

## A whole project in one run

```
/lt-dev:ticket-batch [<Linear project>]
```

Works every ticket of the project in Open or Fix needed that is yours or unassigned, each through
`/lt-dev:ticket-cycle`; without a project it takes the one of the current repository. All questions come first: one
`ticket-analyst` per ticket prepares the relevance check, the ADR check and a decision brief for every open point, read-only
and in parallel, and you settle everything in a few rounds, including the Linear status after the merge; the review
runs for every ticket. The tickets are then built one after another without a question, each on top of the one before it, so the last
branch is exactly what you test and what lands. You get one test package for all tickets on a prepared stack and
approve once; only then are the tickets merged in order, each merge request with its own commits only, followed by one
deploy check. A question that comes up during the build is set aside and asked in one round before the test. Content
work and tickets of other repositories stay out, and the run's state survives a `/clear`.

## Before a promotion: the dev review

```
/lt-dev:dev-review [<Linear project>]
```

Reviews the sum of everything in Dev Review before `dev` goes to the next stage. Read-only agents summarize the tickets
in groups, `/lt-dev:review` checks the whole range against the stage, and the run works out what the migrations, the
config, the mails and the feature switches do on that stage, account by account. It writes one test guide for all
tickets, walks it in the browser on the stage itself and resets every record it changed, so you can walk the same steps
afterwards. You get one report with risks, the walked guide and explanations of the project's terms. The fix branch and
the promotion follow only after your approval, then a check of the stage and a briefing draft for whoever accepts there.

## Framework consumption modes (nest-server)

lenne.Tech API projects can consume `@lenne.tech/nest-server` in one of two modes:

- **npm mode** (classic): `@lenne.tech/nest-server` is installed as a dependency. Framework source lives in `node_modules/@lenne.tech/nest-server/`. Imports use the bare specifier `from '@lenne.tech/nest-server'`. Updated via `/lt-dev:backend:update-nest-server` → `nest-server-updater` agent.
- **vendored mode**: the framework's `core/` directory is copied directly into the project at `<api-root>/src/core/` and managed as first-class project code. There is NO `@lenne.tech/nest-server` npm dependency. Imports use relative paths (`from '../../../core'`). Local patches are allowed and logged in `<api-root>/src/core/VENDOR.md`. Updated via `/lt-dev:backend:update-nest-server-core` → `nest-server-core-updater` agent; local changes are proposed back upstream via `/lt-dev:backend:contribute-nest-server-core` → `nest-server-core-contributor` agent.

**Detection**: `test -f <api-root>/src/core/VENDOR.md` → vendored, else npm. The `detect-nest-server` hook, the `nest-server-updater` agent, and the `nest-server-core-vendoring` skill all perform this check automatically and branch accordingly. All skills and agents that reference framework files (`generating-nest-servers`, `building-stories-with-tdd`, `backend-dev`, etc.) carry a preamble listing both path conventions.

## Databases (nest-server 12.1+)

From nest-server 12.1 on a project stores its data in MongoDB (the default), PostgreSQL, MySQL 8.4 / MariaDB 11.8, or several of them, model by model.

- **Choosing one**: a new project, or a new module that would need another database, is decided by the procedure in `generating-nest-servers` → `reference/choosing-a-database.md`: an external requirement wins; PostgreSQL on relational, reporting or finance signals, or when the database itself must keep tenants apart; MongoDB otherwise; hybrid only with a named reason and cost; MySQL / MariaDB only on a requirement (login from 12.1.1 on, without row-level security). The SQL engine is TypeORM unless the team asks for Kysely or Drizzle. The decision round (`grilling-decisions`) and the `architect` agent ask it, and the answer is recorded as `## Database` in the project's root `CLAUDE.md` and as an ADR.
- **Seeing it**: the `detect-lt-dev` hook shows the project's database and engine next to its `lt dev` URLs: the local MongoDB URI, and for SQL the database `lt dev` created for the stack (the registry's `dbUrls`, lt CLI 1.54.0 or newer), otherwise where the API takes its connection from (`database.url` in `src/config.env.ts`, env `NSC__DATABASE__URL`).
- **Reviewing it**: `backend-reviewer` and `security-reviewer` check native database access: SQL with interpolated values or identifiers, native queries on tenant-scoped tables without a `tenant_id` filter on MySQL / MariaDB, raw rows returned unmapped with secret columns, an engine's own `synchronize` or migration generator, and connections or pools opened past the data store.
- **Updating**: `nest-server-updating` and the core updater know both databases and the 12.1 migration guides, bring an outdated `extras/sync-packages.mjs` to the starter's state before `pnpm run update`, and check for duplicate `mongoose`, `@nestjs/core` and SQL engine versions afterwards.

## Linear conventions

**New tickets are created in `Open` — always, unless the user explicitly asks for
another status.** This is not cosmetic: the auto-pick pool of
`/lt-dev:take-ticket` and `/lt-dev:ticket-cycle` is *Open ∪ Fix needed* and
deliberately **excludes `Backlog`** (what the team consciously deferred must not
be picked up automatically). A ticket filed in `Backlog` is therefore invisible to
the whole cycle until someone moves it by hand.

This applies everywhere a ticket is created — the guided `/lt-dev:create-*`
commands, follow-ups spun off during `take-ticket` / `ticket-cycle` / `review`,
and ad-hoc tickets created directly via the Linear MCP.

**Before a new ticket is created, the team is searched for one that already covers it.** The
guided `/lt-dev:create-story`, `/lt-dev:create-task` and `/lt-dev:create-bug` search with three to
five phrases, read every candidate, and on a match let the user extend the existing ticket, link
the new one to it, or create it anyway. Tickets Claude proposes on its own run the same search and
extend a match without asking (see below).

Two deliberate exceptions:

- **A ticket Claude proposes on its own initiative goes to `Triage`, not `Open`,** with a
  `KI-Vorschlag` label and no assignee. `Open` means somebody committed to the work; a machine's
  suggestion has not been decided yet, and Triage is where that decision happens. Where the team
  has no Triage state, such a ticket falls back to `Open` — still never `Backlog`. The rules,
  including the duplicate search that runs first, live in the `filing-ai-proposed-tickets` skill.
- **A follow-up that can only be worked after the current change is merged** is not created at all
  until that merge has landed (see the dependency gate in `take-ticket` STEP 9a) — precisely
  because an `Open` ticket is immediately pickable by a parallel session.

**In a project that spans several repositories, every ticket names its repository in its
description:** `**Repo:** \`<owner>/<repo>\``, or `**Repo:** — (Inhalt)` plus the label `Inhalt` for
content work without a merge request. A ticket without the line is worked in the repository of the
session that picks it. `take-ticket` reads the line before it cuts a branch, offers the ticket to a
live session in the named repository, and implements it there itself when none takes it, after the
user has moved the session there with `/cd`.

## Further Reading

The comprehensive guide for the full lenne.Tech fullstack ecosystem — covering both the `lt` CLI and this `lt-dev` plugin — is maintained in the CLI repository:

- **[LT-ECOSYSTEM-GUIDE](https://github.com/lenneTech/cli/blob/main/docs/LT-ECOSYSTEM-GUIDE.md)** — Full reference: architecture, CLI commands, plugin commands, agents, skills, vendor-mode workflows, decision matrix, glossary
- **[VENDOR-MODE-WORKFLOW](https://github.com/lenneTech/cli/blob/main/docs/VENDOR-MODE-WORKFLOW.md)** — Step-by-step guide: npm → vendor conversion, update workflows, vendor → npm rollback, troubleshooting

Both documents reference each other and are kept in sync with CLI releases.

## For lenne.Tech team members

Authorized lenne.Tech team members have access to **additional internal plugins** via a private, unlisted marketplace (separate from the public `lenne-tech` marketplace). Access and setup are covered in internal onboarding — ask your team lead if you don't have it yet.

## License

MIT - lenne.tech GmbH
