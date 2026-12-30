# Claude Code Marketplace & Plugin Development

This repository is a **Claude Code marketplace** containing plugins, agents, commands, hooks, skills, and scripts. When working in this codebase, you are developing Claude Code extensions - apply best practices accordingly.

## Automatic Quality Assurance

**CRITICAL:** Before ANY modification to this package, use the `developing-claude-plugins` skill to ensure:
- Consistency with existing patterns and structure
- Adherence to current Claude Code best practices
- Optimal configuration and naming conventions

## Documentation Sources (MUST READ before implementation)

All Claude Code best practices are cached locally in `.claude/docs-cache/*.md`. This is the **single source of truth** for this repository.

### Documentation Cache

| File | Content |
|------|---------|
| **Authoring elements** | |
| `skill-building-guide.md` | Anthropic's official complete guide to building skills **(primary reference)** |
| `platform-skills-best-practices.md` | Skill authoring best practices and patterns **(primary source)** |
| `skills.md` | Skill and command frontmatter and configuration (commands are skills; there is no separate command page) |
| `sub-agents.md` | Agent configuration and tools |
| `hooks.md` | Hook event types and JSON structure |
| `mcp.md` | MCP server configuration |
| `tools-reference.md` | Built-in tool names and behaviour — the authority for `tools` / `allowed-tools` entries, including which task-tracking tools exist on which model |
| `permissions.md` | Permission rule syntax behind `allowed-tools`, `permissions.json` patterns and hook `if` |
| `model-config.md` | Model aliases and what they resolve to, effort levels and their per-model defaults, frontmatter `effort`, `ultrathink` |
| `features-overview.md` | When to use CLAUDE.md, skills, subagents, hooks, MCP and plugins |
| `commands.md` | Built-in commands and bundled skills — names a plugin command must not shadow |
| **Prompting the current models** | |
| `claude-prompting-best-practices.md` | Prompting techniques across current Claude models |
| `prompting-claude-opus-5-6.md` | Model-specific guidance for the default model: effort calibration, early stops in unattended runs, progress updates |
| `whats-new-opus-5-6.md` | What changed with Opus 5.6 at the API and behaviour level |
| `effort.md` | Effort parameter: levels, per-model recommendations and defaults |
| **Plugins and marketplace** | |
| `plugins.md` | Plugins overview and the reading map for the plugin pages |
| `plugins-components.md` | Skills, hooks, MCP servers, agents and other components inside a plugin, including which agent frontmatter fields plugin agents honor |
| `plugins-reference.md` | `plugin.json` manifest reference: fields, path forms, `userConfig`, environment variables |
| `plugins-loading.md` | Where each plugin loads from, which settings decide it, why an update changed nothing |
| `plugins-create.md` | Building and testing a plugin without a marketplace |
| `plugins-cli-reference.md` | `claude plugin` commands (`validate`, `eval` …), `/plugin`, `/reload-plugins` |
| `plugin-evals.md` | `claude plugin eval`: testing skill triggering and plugin behaviour, CI gating |
| `plugins-measure.md` | A plugin's token cost and usage |
| `plugin-dependencies.md` | Plugin dependencies and version ranges |
| `plugin-marketplaces.md` | Creating a marketplace from `marketplace.json` |
| `plugins-marketplace-reference.md` | `marketplace.json` reference: fields, plugin entries, source objects |
| `plugins-host-marketplace.md` | Hosting a marketplace, releasing updates and renames without breaking installs |
| `plugins-publish.md` | Publishing, with a pre-release checklist |
| `plugin-relevance.md` | Relevance blocks that let Claude Code suggest a plugin |
| `plugin-hints.md` | The CLI marker that suggests installing a plugin |
| `discover-plugins.md` | How users install and manage plugins |
| `plugins-security.md` | What a plugin can do on a user's machine; how users review it |
| `plugins-troubleshooting.md` | Plugin error messages by stage |
| `mods-overview.md` | Mods: what a mod adds, installing one, trust, turning mods off, where mods run, comparison with settings hooks, skills and MCP |
| `mods-create.md` | Writing a mod by asking Claude or by hand; the reload, validate and test loop |
| `mods-reference.md` | Mods reference: hooks module files, events and their return values, mods API methods, render sites, elements per app, limits, settings |
| `mods-interface.md` | Drawing panes and the band above the prompt, changing what Claude Code already draws, input, state |
| `mods-gallery.md` | Interface elements with sample code |
| `mods-events.md` | Observing, rewriting or answering tool calls, prompts and turns; the order mods run in, including where settings hooks run |
| `mods-api.md` | Commands, tools, model calls, timers, messages between sessions, files, processes and network |
| `mods-test.md` | `claude plugin test`: firing events, stubs, mocks, drawing tests |
| `mods-troubleshoot.md` | Why a mod does nothing, refusal messages, debug log |
| `mods-admin.md` | Managed-settings controls for mods, the built-in `sec-default` guard, policy mods |
| **Sessions, parallelism, configuration** | |
| `agent-teams.md` | Agent Teams coordination, messaging, hooks, and best practices |
| `cross-session-messaging.md` | Messaging between independent sessions: `ListAgents`/`SendMessage`, inbound controls, `notify_when_idle`, the inbox socket **(primary source)** |
| `worktrees.md` | Worktree isolation for sessions and subagents: `isolation: worktree`, `worktree.baseRef`, cleanup |
| `workflows.md` | Dynamic workflows orchestrating many subagents |
| `common-workflows.md` | Prompt recipes, resuming sessions, Plan Mode, delegating to subagents, piping Claude into scripts |
| `best-practices.md` | Claude Code best practices |
| `memory.md` | CLAUDE.md structure and usage |
| `settings.md` | Settings files, scopes and precedence |
| `settings-reference.md` | Full settings key reference, including `crossSessionInbound`, `isolatePeerMachines`, `dialogExpiry`, `worktree.baseRef` |
| `cli-reference.md` | CLI options and flags |
| `env-vars.md` | Environment variables exported to hooks and Bash, including `CLAUDE_CODE_MESSAGING_SOCKET` and `CLAUDE_CODE_MESSAGING_TOKEN` |
| `agents.md` | Subagents, agent view, agent teams, dynamic workflows and projects compared |
| `goal.md` | `/goal` completion conditions for long-running tasks |
| `headless.md` | `claude -p`: running Claude Code programmatically, the harness for empirical hook and skill tests |
| `permission-modes.md` | Permission modes and how elements behave under each |
| `sandboxing.md` | The sandboxed Bash tool: what it isolates and when to use it |
| `sandbox-setup.md` | Turning the sandbox on, prerequisites per platform |
| `sandbox-reference.md` | Sandbox settings, what hooks, launchers and MCP servers may reach under it |
| `sandbox-troubleshooting.md` | Sandbox failures and their fixes |
| `scheduled-tasks.md` | `/loop` and scheduled tasks: self-paced mode, `ScheduleWakeup`, unattended permission rules |
| `ship-command.md` | Built-in `/ship` and `/steward`, which `git:ship` has to stay apart from |
| `code-mode.md` | Code mode: calling tools from code, and what it means for tool grants |
| `large-codebases.md` | Monorepos: nested CLAUDE.md, sparse worktrees, code intelligence |
| `claude-directory.md` | What Claude Code reads from `.claude/` and `~/.claude/` |
| `context-window.md` | What loads into context automatically and what each element costs |
| `prompt-caching.md` | Claude Code's prompt caching: invalidation, effort changes, CLAUDE.md edits |
| `debug-your-config.md` | Why CLAUDE.md, settings, hooks, MCP servers or skills do not take effect |
| `hooks-guide.md` | Hook recipes and the `if` field in practice |
| `output-styles.md` | Output styles, including ones a plugin can ship |
| `channels-reference.md` | Channel contract for MCP servers that push events into a session |
| `errors.md` | Runtime error messages with meaning and fix |
| **Upstream and reference** | |
| `github-changelog.md` | Claude Code changelog |
| `github-plugins-readme.md` | Plugin structure, examples (from GitHub) |
| `github-official-plugins.md` | Official plugin standards, quality guidelines (from GitHub) |
| `github-skills-readme.md` | Skill specifications, templates (from GitHub) |
| `lt-cli-reference.md` | lt CLI command reference |
| `owasp-secure-coding-checklist.md` | OWASP Secure Coding Practices (security reference) |

**Pages split upstream, not duplicates.** `settings` covers files and precedence while every key lives in
`settings-reference`, so a key looked up only in `settings.md` can come back absent while being fully documented
(`crossSessionInbound`, `isolatePeerMachines` and `dialogExpiry` are the concrete case). `common-workflows` likewise
handed its worktree material to `worktrees`, and `sandboxing` its settings, setup and troubleshooting to the three
`sandbox-*` pages. When a cache update reports a page shrinking sharply, check the live page
for content that moved to a page of its own, add that page as a source, then accept the smaller page with
`--source=<name> --accept-shrink`.

### Cache Management

- **Configuration:** `.claude/docs-cache/sources.json` (SINGLE SOURCE OF TRUTH)
- **Auto-Update:** The `/optimize` command checks for version changes and offers to update

**Scripts:**

| Script | Description | Usage |
|--------|-------------|-------|
| `update-docs-cache.ts` | Downloads & converts documentation | `bun .claude/scripts/update-docs-cache.ts [--source=<name>] [--accept-shrink]` |
| `check-cache-version.ts` | Checks if cache is outdated | `bun .claude/scripts/check-cache-version.ts` |
| `check-cache-integrity.ts` | Verifies all cache files exist | `bun .claude/scripts/check-cache-integrity.ts [--fix]` |
| `check-cross-references.ts` | Verifies markdown links and "Rule N" references across `plugins/` resolve | `bun .claude/scripts/check-cross-references.ts [--json] [--plugin=<name>]` |
| `check-docs-coverage.ts` | Lists code.claude.com pages the cache lacks (minus `coverage.ignore`) | `bun .claude/scripts/check-docs-coverage.ts [--json]` |
| `changelog-delta.ts` | Prints changelog entries newer than a version | `bun .claude/scripts/changelog-delta.ts --from=<version> [--to=<version>] [--stat]` |

**Source types in `sources.json`:**
- `md`: Markdown served directly — GitHub raw files, and the `.md` form of every code.claude.com and platform.claude.com page (downloaded as-is, relative links made absolute, the llms.txt preamble and YAML frontmatter turned into one `# Title` heading). **Prefer this for Anthropic docs:** the rendered pages lose every heading, the `.md` form keeps them and carries more content.
- `html`: HTML pages (converted to Markdown via Turndown)
- `spa`: Single Page Applications (rendered with Playwright, then converted) — fallback for sites without a `.md` form
- `pdf`: PDF documents (converted to Markdown by hand; the script skips them)

**Error handling:** If a source fails to fetch, existing cache is preserved (no data loss)

### Fallback Strategy

If documentation cache is insufficient:

1. **WebSearch:** Use `WebSearch` with query: `"Claude Code [topic] documentation site:anthropic.com OR site:claude.com"`
2. **Claude's Built-in Knowledge:** Claude knows Claude Code best practices (Knowledge Cutoff: May 2025)

## Repository Structure

```
claude-code/
├── .claude/                  # Project-level Claude Code extensions
│   ├── docs-cache/           # Cached Claude Code documentation (Markdown)
│   │   ├── sources.json      # URL configuration (SINGLE SOURCE OF TRUTH)
│   │   └── *.md              # Auto-generated from sources.json
│   ├── scripts/              # Utility scripts
│   │   ├── update-docs-cache.ts    # Downloads & converts docs (parallel)
│   │   ├── check-cache-version.ts  # Checks if cache is outdated
│   │   ├── check-cache-integrity.ts # Verifies all cache files exist
│   │   ├── check-docs-coverage.ts  # Lists docs pages the cache lacks
│   │   ├── changelog-delta.ts      # Changelog entries since a given version
│   │   ├── check-cross-references.ts # Verifies links across plugins/
│   │   ├── types.ts                # Shared TypeScript types
│   │   └── modules.d.ts            # Ambient module declarations (a types.d.ts next to types.ts is ignored by TypeScript)
│   ├── skills/               # Project-specific skills
│   │   └── marketplace-optimizer/
│   │       ├── SKILL.md              # Marketplace optimization orchestrator
│   │       ├── house-rules.md        # Settled decisions, each with its reason
│   │       └── agent-protocol.md     # Modes, evidence and report format for optimizer agents
│   ├── agents/               # Project-specific agents (optimizer specialists)
│   │   ├── optimizer-skills.md       # Skills optimization expert
│   │   ├── optimizer-commands.md     # Commands optimization expert
│   │   ├── optimizer-agents.md       # Agents optimization expert
│   │   ├── optimizer-hooks.md        # Hooks optimization expert
│   │   ├── optimizer-mcp.md          # MCP optimization expert
│   │   └── optimizer-marketplace.md  # Cross-references & features expert
│   └── commands/             # Project-specific commands
│       └── optimize.md       # /optimize command
├── .claude-plugin/
│   └── marketplace.json      # Marketplace definition
├── .github/workflows/        # plugin-ci.yml (validate, tests, budgets, invariants), secrets-guard.yml (scanner backstop), docs-rebuild.yml (docs.lennetech.app)
├── .githooks/                # pre-commit + pre-push secret/client-data guard (enable with scripts/install-hooks.sh)
├── docs/                     # adr/ (this repository's ADR log, index in adr/README.md), user docs published on docs.lennetech.app, internal/ (not published, e.g. FRAMEWORK-COMPATIBILITY.md)
├── scripts/                  # Repository scripts: bump-version.ts (release), install-hooks.sh, scan-secrets.sh,
│                             # __tests__/ (scanner self-test)
├── plugins/
│   ├── lt-dev/               # Main plugin
│   │   ├── .claude-plugin/
│   │   │   └── plugin.json   # Plugin manifest
│   │   ├── agents/           # Autonomous agents (.md files)
│   │   ├── commands/         # Slash commands (.md files, can be nested)
│   │   ├── hooks/            # Event hooks
│   │   │   ├── hooks.json    # Hook definitions; `modules` loads register.js as a mod
│   │   │   ├── register.js   # Hooks module (mod): plugin-updates.js keeps lenne.Tech plugins current
│   │   │   ├── __tests__/    # *.test.ts for the module, run by `claude plugin test` in plugins/lt-dev
│   │   │   └── scripts/      # Hook handler scripts (.sh, .ts) with __tests__/
│   │   ├── scripts/          # Plugin helper scripts referenced by commands/agents/skills
│   │   │                     # (e.g. discover-check-scripts.sh); commands grant each one by exact name per
│   │   │                     # turn (Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/peer-ledger.sh:*)), never
│   │   │                     # scripts/* — a `*` in a path also matches ../ (house rule 24c)
│   │   ├── skills/           # Context-aware expertise (SKILL.md + references)
│   │   ├── evals/            # `claude plugin eval` suite (results/ is git-ignored): trigger/, quality/, agent/ cases;
│   │   │                     # selftest/ proves each judge rubric (selftest.mjs sync|verify), compare-arms.mjs
│   │   │                     # compares a main and a candidate run for paired A/B measurements
│   │   ├── context-budget.json  # Accepted always-on size (skill listing, agents, hook context), gated by scripts/context-budget.mjs
│   │   ├── rule-invariants.json # Rules kept in several files (sections, phrases, report contracts), checked by scripts/rule-invariants.mjs
│   │   ├── permissions.json  # Bash permission patterns for auto-approval
│   │   ├── permissions.schema.json  # JSON Schema for permissions validation
│   │   └── .mcp.json         # MCP server dependencies
│   ├── lt-offers/ · lt-showroom/   # Offer and showcase platforms (MCP-backed), each with hooks/ (topic detectors)
│   │                             # and context-budget.json; lt-showroom also ships screenshot-session.mjs +
│   │                             # browser helpers with a node --test suite in scripts/
│   └── lt-tools/             # General-purpose tools (website mirror + comparison):
│                             # skills/ + commands/ + context-budget.json + dependency-free Node scripts with
│                             # node --test suites in scripts/__tests__/
```

## Architecture Decisions

Why this repository is built the way it is lives in two places that complement each other:

- `docs/adr/` (index: `docs/adr/README.md`): the architecture decisions, one ADR each (repository and plugin layout,
  plugin isolation, public and private marketplace, docs cache, secret guard, hooks, releases, CI, language).
- `.claude/skills/marketplace-optimizer/house-rules.md`: the settled optimization rules for plugin elements, each with
  its reason. An ADR cites a house rule instead of repeating it.

Before changing the repository layout, plugin structure, distribution, release flow, CI or security setup, check the
accepted ADRs there.

- A change that contradicts an accepted ADR is made only when the task explicitly orders that change, or after the
  maintainer explicitly approves it; a new ADR then supersedes the old one. Otherwise name the conflict (which ADR,
  its reason, what would change) and ask.
- A new architecture decision with lasting consequences gets its ADR in the same change; a new optimization rule goes
  into `house-rules.md`.
- The log is public: no secrets, customer data, internal hosts or personal data. `node plugins/lt-dev/scripts/adr.mjs
  check` lints it.

## Important: Plugin Isolation

**CRITICAL:** The `plugins/` directory is deployed to client machines and runs in isolation.

| Location | Access | Can Reference |
|----------|--------|---------------|
| `.claude/` | This repository only | Everything in this repo |
| `CLAUDE.md` | This repository only | Everything in this repo |
| `plugins/` | **Client machines** | Only files within `plugins/` |

**Consequences:**
- Elements in `plugins/` **cannot** access `.claude/docs-cache/`, `.claude/scripts/`, or any other repository files
- Elements in `plugins/` must use **external sources** (WebFetch to GitHub, WebSearch) for documentation
- Elements in `.claude/` and `CLAUDE.md` **can** access `plugins/` and all repository files

**When developing plugin elements:**
- Use `WebFetch` with GitHub raw URLs for documentation
- Use `WebSearch` for Claude Code documentation lookups
- Never reference paths like `.claude/docs-cache/` or `bun .claude/scripts/...`

## Configuration Files (MUST UPDATE when adding features)

### permissions.json
Defines Bash command patterns that can be auto-approved without user confirmation.

**Update when:**
- Adding new Bash commands to skills or agents (npm, lt, npx, etc.)
- Creating new skills that use CLI tools

**Structure:**
```json
{
  "permissions": [
    {
      "pattern": "Bash(npm test:*)",
      "description": "Run npm test commands",
      "usedBy": ["skill-name-1", "skill-name-2"]
    }
  ]
}
```

**Rules:**
- Always add `usedBy` array with skill/agent names that need the permission
- The lt CLI copies every pattern into the user's global `~/.claude/settings.json`, so it applies in every project.
  A pattern names the narrow command its description states (`Bash(pnpm run test:*)`, `Bash(cp .env.example .env)`).
  A `*` also matches extra arguments, so a rule for a command that takes several targets (`rm`, `cp`, `curl`) is never
  narrow: `Bash(rm -rf tmp/ci-local/*)` also deletes `src` in `rm -rf tmp/ci-local/x src` (measured 2026-10-18);
  broad tools such as `curl`, `node`, `docker run`, `git push`, `rm`, `cp`, `mv` are granted per turn through a
  command's `allowed-tools` instead (house rule 24c)
- `:*` is a trailing wildcard only at the very end; a colon elsewhere is literal, so `test\:e2e` and `scripts/:*` never
  match. Settings rules do not expand `${CLAUDE_PLUGIN_ROOT}`, and a `*` in a script path also matches `../`, so
  `permissions.json` holds no rule for plugin scripts; commands grant each script by exact name per turn
- A skill whose `allowed-tools` grant only side-effect-free plugin scripts by exact name gets a named
  `Skill(lt-dev:<skill>)` rule, so it loads and runs them without a prompt (house rule 8a,
  `scripts/permissions.test.mjs`). No global rule for commands Claude Code already treats as read-only (`git log`,
  `git diff` …): a prefix rule only bypasses its flag analysis (`git log --output=<file>` writes any file)
- A pattern that is narrowed or dropped moves to the top-level `formerPatterns` array; the lt CLI removes each one
  once from existing settings. The array only grows: a user who updates for the first time after several releases
  needs every old entry. Never list a pattern another plugin still ships, and never an internal host or address
  (this repo is public; such a rule is removed by hand)
- Keep descriptions clear and concise

**Validation:** Use `permissions.schema.json` for IDE autocompletion and validation. Reference it via `"$schema": "./permissions.schema.json"` in permissions.json.

### .mcp.json
Defines MCP (Model Context Protocol) servers required by the plugin.

**Update when:**
- Commands or skills require external MCP tools (Linear, Chrome DevTools, etc.)
- Adding new integrations that use MCP servers

**Current servers:**
| Server | Type | Used By |
|--------|------|---------|
| `chrome-devtools` | stdio | validating-changes-in-browser, dev-review, developing-lt-frontend, building-stories-with-tdd, managing-dev-servers, vibe commands, frontend-reviewer, ux-reviewer, a11y-reviewer, frontend-dev agent (browser testing & debugging); across plugins the lt-showroom screenshot-generator agent and the lt-tools saving-websites-locally skill (optional, needs lt-dev installed) |
| `linear` | http | adr, briefing, dev-review, take-ticket, ticket-cycle, ticket-batch, ticket-analyst, resolve-ticket, spec-to-tasks, create-story, create-ticket (indirectly, through create-story / create-task / create-bug), create-task, create-bug, review, debug, interview, linear-comment, dev-submit, git:ship, rebasing-branches, branch-rebaser, backend-reviewer, code-reviewer, frontend-reviewer, writing-linear-comments, filing-ai-proposed-tickets (issue tracking, project management, issue documents for long-form detail) |
| `nuxt-ui-remote` | http | developing-lt-frontend, figma-to-code, frontend-dev agent, an offers schema sync in the internal marketplace (Nuxt UI component reference from the official endpoint `https://ui.nuxt.com/mcp`) |

**Tool naming:** a plugin-bundled server's callable tool name is `mcp__plugin_<plugin>_<server>__<tool>` — e.g. `mcp__plugin_lt-dev_chrome-devtools__take_snapshot`. The unscoped form (`mcp__chrome-devtools__…`) never matches for a bundled server, so an `allowed-tools` entry written that way silently grants nothing.

**Pin stdio server versions.** A stdio server started through npx names an exact version, never `@latest`: resolving "latest" costs an npm-registry roundtrip on every start (measured 3-22s) against Claude Code's 30s MCP startup timeout, so a slow network becomes a server that never comes up. It also runs through a launcher script that sources `scripts/lib/ensure-node-path.sh` first, because Claude Code starts MCP servers with a minimal PATH that misses fnm/nvm/volta/asdf/mise. `chrome-devtools` is the model: its launcher uses a globally installed binary only when that binary is at the pinned version, and otherwise starts the pin through npx (house rule 24b). `linear` and `nuxt-ui-remote` are HTTP endpoints and need no launcher.

**Prove a server speaks MCP before shipping it.** Run its exact launch command and send an `initialize` plus `tools/list`; every tool name the plugin references must appear in the reply. Observed 2026-09-24: `nuxt-ui-remote` pointed at the npm package `nuxt-ui-mcp@1.0.1`, whose `bin` file has no shebang (the shell ran it, `import` resolved to ImageMagick) and which only serves HTTP on port 3000 — sessions reported `CONNECTION_CLOSED`, while the official endpoint `https://ui.nuxt.com/mcp` answered with the tools the plugin needs.

**Figma runs through the official `figma` plugin, not through lt-dev.** All Figma work — `figma-init`, `figma-research`, `figma-to-code`, and the `--figma=<url>` flag of `take-ticket` / `ticket-cycle` — uses `mcp__plugin_figma_figma__*`, served by that plugin's HTTP endpoint. lt-dev declares no Figma server of its own, so the plugin is a **required companion** for those commands; everything else in lt-dev works without it.

### plugin.json
Plugin manifest with metadata. Update `version` before releases.

## Element Types & When to Use

| Element | Purpose | Activation |
|---------|---------|------------|
| **Skill** | Contextual expertise that enhances capabilities | Auto-detected or manually invoked |
| **Command** | User-triggered actions via `/command-name` | Explicit user invocation |
| **Agent** | Autonomous task execution with specific tools | Spawned by the Agent tool |
| **Hook** | Automated responses to events | Event-triggered (PreToolUse, PostToolUse, UserPromptSubmit, Stop, SubagentStart, SubagentStop, SessionStart, SessionEnd, etc.) |
| **Script** | Utility functions for hooks or CLI | Called by hooks or directly |

## File Naming Conventions

- **Skills**: `SKILL.md` (main) + supporting `.md` files in skill directory
- **Commands**: `command-name.md` (kebab-case)
- **Agents**: `agent-name.md` (kebab-case)
- **Hooks**: `hooks.json` + referenced scripts

## YAML Frontmatter Requirements

### Skills (SKILL.md)
```yaml
---
name: skill-name
description: Concise description for auto-detection (max 1024 chars). Must explain WHEN to use this skill. Include trigger terms for auto-detection.
# Optional fields:
allowed-tools: Read, Grep, Glob  # Tools that run without a prompt; disallowed-tools blocks tools
model: sonnet | opus | haiku     # Override default model
# effort: omit it unless a measurement shows a gain (house rule 10)
context: fork                     # Run in isolated sub-agent
user-invocable: false            # Hide from slash command menu
---
```

### Commands
```yaml
---
description: What this command does (shown in /help)
# Optional fields:
allowed-tools: Bash(git:*), Read  # Tools that run without a prompt (no restriction)
argument-hint: "[branch-name]"    # MUST quote values with brackets (YAML parses [...] as arrays)
model: haiku                      # Use specific model
# effort: omit it — the command then runs at the session level; pin only with an agent-case measurement (house rule 10)
disable-model-invocation: false   # true blocks model invocation, including through the Skill tool
---
```

### YAML Quoting Rules
- **`argument-hint`**: Always quote values containing `[...]` brackets: `"[arg-name]"`
- **`description`**: Quote with single quotes when containing embedded `"..."` double quotes: `'Activates when user mentions "keyword"'`
- **Validation**: Run `claude plugin validate plugins/lt-dev` to catch YAML parse errors

### Agents
```yaml
---
name: agent-name                 # required
description: When and how to use this agent   # required
model: inherit                   # inherit | sonnet | opus | haiku — lt-dev agents inherit the session model
# effort: omit it — unpinned = session level; pin only with an agent-case measurement and an Effort policy note (house rule 10)
tools: Bash, Read, Grep, Glob, Write, Edit, ...   # names from tools-reference.md; omit to inherit all
skills: optional-skill-names     # preloads skill content (listing `Skill` in tools does not)
---
```

Plugin-shipped agents ignore `permissionMode`, `mcpServers` and `hooks`. Task-tracking tools (`TaskCreate` … /
`TodoWrite`) are absent on current models unless the user opts in, so agents describe their work as phases whose
outcomes go in the final report instead of mandating a to-do tool. `isolation: worktree` in frontmatter isolates every
spawn from the default branch (not the caller's HEAD); callers pass isolation per spawn when they need it.

## Quality Standards

### Description Guidelines
- **Skills**: Focus on WHEN to use (triggers auto-detection)
- **Commands**: Focus on WHAT it does
- **Agents**: Focus on WHAT tasks it handles autonomously

### Structural Consistency
- Use consistent heading levels (# for title, ## for sections)
- Include examples for complex workflows
- Reference related elements explicitly
- Keep markdown clean and scannable

### Best Practices
- One responsibility per element
- Clear separation between skill (expertise) and command (action)
- Prefer composition over duplication
- Document dependencies between elements
- Test all commands and workflows manually

### Content Rules
- **No history references:** Never mention "new", "updated", "changed from", or version-specific info in descriptions
- **Timeless documentation:** Write as if features always existed (no "since v2.1" or "added in")
- **Compact content:** Minimize tokens while maintaining clarity and completeness
- **No over-compression:** Never remove important information for token savings

#### Exception: documented incidents are kept, deliberately

The two rules above target *changelog noise* — a feature described by when it arrived rather than by what it does. They do **not** cover the incident notes that carry a rule's reason:

> Observed live: an MR merged on a `pending` pipeline, so the full validation ran post-merge on `dev` instead of gating the merge.

That sentence is why the rule around it exists. It names a concrete failure, so a future reader can tell whether the rule still applies to their situation, and a future optimizer cannot quietly delete it as "obviously redundant". Stripped to a timeless paraphrase, the rule survives but its justification does not, and the next person removes the rule.

**Keep** an incident note when it records something actually observed and names the failure precisely: the deploy that served a 22h-old build while reporting healthy, the advisory that went green in the audit but stayed vulnerable. State the observed effect and, where there is one, the number or the measuring date ("measured on 2026-10-06") — that is what makes it checkable rather than folklore.

**Without ticket numbers and without the story.** No Linear ID in elements, comments, test names, commit messages, changelogs or release notes, and no project name or circumstances that identify one: outside lenne.Tech nobody can open the ticket, so the ID explains nothing. Write the reason itself into the text. The trace goes the other way: a comment in the ticket names repository, short commit SHA and version. CVE and GHSA IDs and links to public upstream issues stay.

**Do not** turn this into a licence for version chatter. "Added in v5.4.0", "new since 2.1.80", "recently changed" in a description are still exactly what the rules above forbid.

**Security is the exception to this exception.** This repository is public. A security incident, a weakness of a running
system and everything about our own infrastructure stay out of it: here stands the rule with the principle it protects, the
precise version belongs in the private marketplace. The same holds for findings from customer projects, also anonymous ones.

The test: does the passage explain **why a rule exists** (keep), or merely **when something was built** (cut)?

## Creating New Elements

Use the `/lt-dev:plugin:element` command to interactively create new elements with:
- Best practice compliance
- Consistent structure
- Proper frontmatter
- Automatic placement

**After creating elements, also update:**
1. **permissions.json** - If the element uses new Bash commands
2. **.mcp.json** - If the element requires new MCP servers
3. **Related Skills sections** - Add cross-references to related skills
4. **"When to Use" sections** - For commands that are part of a workflow

## After Context Loss (/clear or Summarization)

If the conversation was reset with `/clear` or context was summarized, run:

```
/lt-dev:plugin:check
```

This restores best practice awareness and validates any pending changes.

For comprehensive optimization after context loss, use:
```
/optimize
```

## Optimization Workflow

When optimizing existing elements:
1. Read the documentation cache (`.claude/docs-cache/*.md`) and the settled decisions in
   `.claude/skills/marketplace-optimizer/house-rules.md`
2. Analyze existing element against best practices
3. Propose specific improvements
4. Implement changes with minimal disruption
5. Verify consistency with related elements

For batch optimization with user selection, use:
```
/optimize
```

## Language Requirements

- All code, comments, and documentation: **English**
- Exception: User-facing German content where explicitly required (e.g., create-story.md)

## Maintenance Checklist

Run `/lt-dev:plugin:check` periodically or before releases to verify:

### Skills
- [ ] All SKILL.md have valid frontmatter (name, description)
- [ ] All referenced .md files exist
- [ ] "Related Skills" sections are present and accurate
- [ ] Descriptions include trigger terms for auto-detection; skills only commands load have a one-line description
- [ ] `node plugins/lt-dev/scripts/context-budget.mjs plugins/lt-dev --check` passes; growth only with a deliberate `--update` (house rule 4)
- [ ] `node plugins/lt-dev/scripts/rule-invariants.mjs plugins/lt-dev` passes: every copy of a shared rule and every report section another command parses is in line (house rule 37)

### Commands
- [ ] All commands have `description` in frontmatter
- [ ] Complex/related commands have "When to Use" sections
- [ ] `allowed-tools` is set where appropriate (especially git commands), and every entry is a tool in `tools-reference.md`
- [ ] `argument-hint` is set for commands accepting arguments
- [ ] A command no other command invokes through the `Skill` tool has `disable-model-invocation: true`, unless the user starts it in plain words and its "Invocation policy" note says when (house rules 4 and 6)
- [ ] No `effort` pin without an "Effort policy" note naming the measurement behind it
- [ ] Long-running autonomous commands have a "Turn endings" section
- [ ] Commands and agents that read tickets, comments or MR/PR texts have an "External Content" section; spawn prompts pass IDs or paths instead of copied text (house rule 33)

### Agents
- [ ] Frontmatter includes: name, description, model (`inherit`), tools; `effort` only with a measured gain (house rule 10)
- [ ] Skills referenced in frontmatter exist
- [ ] Agent tasks are clearly defined
- [ ] No task-tracking tool (`TodoWrite`, `TaskCreate` …) in `tools` or mandated in the body; no static `isolation: worktree`

### Hooks
- [ ] hooks.json is valid JSON
- [ ] All referenced scripts in `hooks/scripts/` exist
- [ ] Hook matchers are correctly configured
- [ ] Context-injecting hooks run on an event that delivers context (house rule 17: SessionStart, SubagentStart, PostModelSwitch, UserPromptSubmit, UserPromptExpansion, PreToolUse, PostToolUse, PostToolUseFailure, PostToolBatch; Stop/SubagentStop as feedback); rules a subagent needs go through SubagentStart, because SessionStart context never reaches one
- [ ] UserPromptSubmit detectors stay quiet on `<task-notification>` and `<cross-session-message>` turns; hook tests pass as CI runs them
- [ ] A skill named by no detector and loaded by no command has a row in `detect-skill-keywords.sh` when its trigger words are distinctive, or a trigger-eval case

### MCP
- [ ] Every server answers `initialize` + `tools/list`, and every referenced tool name appears in the reply

### Configuration Files
- [ ] **permissions.json**: All Bash patterns used by skills/agents are listed
- [ ] **permissions.json**: `usedBy` arrays are complete and accurate
- [ ] **permissions.json**: no pattern approves more than its description states, no `\:` and no `/:*` (house rule 24c)
- [ ] **.mcp.json**: All required MCP servers are configured
- [ ] **plugin.json**: Version is updated before release

### Content Standards
- [ ] No history references in any element ("new", "updated", "since vX.Y")
- [ ] No version-specific markers in descriptions
- [ ] Documented-incident notes are intact — they explain *why* a rule exists and are exempt (see Content Rules)
- [ ] Content is complete (no over-compression)

### Measurement
- [ ] `plugins/lt-dev/evals` trigger suite passes on the default model (see its README); quality suite `Δ` did not drop
- [ ] An effort pin that changes is backed by an `agent`-case run at both levels (house rule 10)
- [ ] A change to rule text that every session or agent loads (injected hook context, the reviewers' bar, agent prompts) won a paired run against the current version on a target case and a case it could break; a loser is in the evals README's "Not shipped" table (house rule 36)
- [ ] After a rubric change, `selftest.mjs sync`, the `selftest` cases and `selftest.mjs verify` confirm every verdict before judge-scored numbers are compared

### Documentation
- [ ] **CLAUDE.md**: Repository structure matches actual layout
- [ ] **CLAUDE.md**: Configuration file docs are current
- [ ] All cross-references between elements are valid

## 🔒 Sicherheit: Keine Kundendaten/Secrets im öffentlichen Marktplatz

**Dieses Repo ist ÖFFENTLICH.** NIEMALS committen: echte Kundennamen/Kundenlisten, Projekt-/Ticket-Zuordnungen mit Kundenbezug, geschäftssensible Notizen (Abrechnungs-/Vertragsdetails), API-Tokens/Secrets, `.env`-Dateien, lokale `/Users/<name>/`-Pfade oder sonstige personenbezogene Daten.

Plugins liefern NUR **anonymisierte Beispiele** (ohne Rechtsform, z. B. „Beispielkunde", „Muster-Kunde"). Echte Stammdaten werden pro Nutzer LOKAL generiert (z. B. `~/.lt-time`) oder liegen in PRIVATEN Repos — nie im Marktplatz.

**Commit/Push in dieses Repo IMMER nur mit ausdrücklicher Freigabe des Maintainers.**

**Schutzschichten** (nach dem Klonen einmalig `scripts/install-hooks.sh` ausführen):
- `scripts/scan-secrets.sh` — Scanner (Secrets, 32-Hex-Tokens, `/Users/`-Pfade, Kunden-Roster mit Rechtsform).
  Zusätzlich Check 7: Kunden-/Projektnamen **ohne** Rechtsform aus der Sperrliste `public-denylist.txt` im privaten Repo `claude-code-internal` (Geschwister-Checkout oder `LT_PUBLIC_DENYLIST`). Dieselbe Liste sperrt interne Infrastruktur: Server-IPs, interne Hostnamen (GitLab, Smoke-Test-Domain), Server- und Runner-Namen, TurboOps-IDs und interne Plugin-Namen, sofern sie kein allgemeiner Begriff sind. Im öffentlichen Repo stehen dafür Platzhalter wie `<gitlab-host>`. Die Liste liegt bewusst nicht hier, sonst veröffentlicht sie genau diese Werte.
  Der Scanner holt den aktuellen Stand über das private Repo; neue Einträge werden dort gepflegt.
  Check 8 fängt Namen, die keine Liste kennt: ein großgeschriebenes Wort, das im Repo noch nie vorkam, in einer **neu hinzugefügten** Zeile neben einem Kunden-Hinweiswort (customer, Kunde, Kundenprojekt, Auftraggeber). Läuft bei `--staged` (pre-commit) und `--range` (pre-push, CI).
- `.githooks/pre-commit` + `.githooks/pre-push` — blocken lokal vor Commit/Push. pre-push prüft den ganzen Stand und zusätzlich jeden gepushten Bereich mit Check 8.
- `.github/workflows/secrets-guard.yml` — CI-Backstop (serverseitig, lokal nicht umgehbar): ganzer Stand, gepushter Bereich mit Check 8, Selbsttest des Scanners (`scripts/__tests__/scan-secrets.test.sh`). Die Sperrliste gibt es auf GitHub bewusst nicht.
- Interne Prüfung mit der Sperrliste (ADR-020): Ein Job im privaten Repo prüft `main` und offene PRs und meldet den Status `lenne.Tech internal denylist`, nur mit Datei und Zeile. Einzelheiten stehen im privaten Repo.
- Ruleset auf `main`: Änderungen kommen über einen PR mit grünen Pflicht-Checks und als Squash-Merge hinein; kein Force-Push, kein Löschen. Releases schreibt `scripts/bump-version.ts`.
- Workflows lesen interne Hosts und Adressen aus **Secrets**, nie aus Actions-Variablen oder der Datei: Das Log ist öffentlich, maskiert werden nur Secrets. Das Secret enthält nur den Host, weil eine curl-Fehlermeldung den Host allein nennt (Beispiel: `LT_DOCS_GITLAB_HOST` in `.github/workflows/docs-rebuild.yml`).
- Empfohlen zusätzlich: GitHub **Secret Scanning + Push Protection**.

Fehlalarm? Datei/Muster in `.secrets-allow` eintragen, für Check 8 ein einzelnes Wort als `word:<Wort>`, mit Bedacht und Review. Ein Wort dort ist öffentlich und schaltet es dauerhaft frei: einen echten Kunden- oder Personennamen nie eintragen, sondern anonymisieren; im Zweifel den Maintainer fragen. Ein Treffer der Sperrliste (Check 7 oder der interne Status) wird nie hier freigeschaltet: den Wert entfernen, bei einem echten Fehlalarm den Eintrag in der Sperrliste im privaten Repo korrigieren.
