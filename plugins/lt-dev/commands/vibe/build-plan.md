---
description: Plan + Build in one go (no interruption)
argument-hint: "[spec-file]"
allowed-tools: Read, Write, Edit, Glob, Grep, Agent, Bash(docker:*), Bash(docker-compose:*), Bash(pnpm run:*), Bash(npm run:*), Bash(yarn run:*), Bash(git:*), Bash(curl:*), mcp__plugin_lt-dev_chrome-devtools__take_screenshot, mcp__plugin_lt-dev_chrome-devtools__navigate_page, mcp__plugin_lt-dev_chrome-devtools__evaluate_script, mcp__plugin_lt-dev_chrome-devtools__take_snapshot, mcp__plugin_lt-dev_chrome-devtools__fill, mcp__plugin_lt-dev_chrome-devtools__click, mcp__plugin_lt-dev_chrome-devtools__list_console_messages, mcp__plugin_lt-dev_chrome-devtools__list_network_requests, AskUserQuestion, Skill(lt-dev:backend:sec-review), Skill(security-review)
disable-model-invocation: true
---

# Full Build (Plan + Build in One Go)

## When to Use This Command

- You have a `SPEC.md` and want complete implementation without interruption
- You trust the automated planning and don't need to review before execution
- You want the fastest path from spec to working implementation

**Related commands:**
- `/lt-dev:vibe:plan` - Create plan only (for review before execution)
- `/lt-dev:vibe:build` - Execute existing plan only

**For higher quality (recommended):**
- Use `building-stories-with-tdd` skill for Test-Driven Development
- TDD workflow: Backend tests → Backend → Frontend E2E tests → Frontend
- TDD ensures comprehensive test coverage and catches bugs early

## Description
Plan + Build in one go (no interruption).

> **Effort policy.** No `effort` in the frontmatter: the command runs at the session's level, so a developer who
> raises effort for a hard build gets it here too. Its planning half was measured on `/lt-dev:vibe:plan` (Opus 5.5,
> `plugins/lt-dev/evals`, 2026-09-25): `medium` met every judge criterion in 4 of 4 runs in 7 to 8 minutes, while
> under `xhigh` 3 of 4 runs passed 25 minutes without finishing; its build half matches the module and feature builds,
> where `medium` equalled `high`. Pin a level only when a measurement shows it adds quality.

**Abort handling:** If the user wants to cancel at any point (e.g., "abbrechen", "stop", "cancel"), acknowledge: "Build abgebrochen.", return the Docker stack to its state before the run (see "Docker Stack After the Run") and stop the process.

## Prompt

### Prerequisites

1. **Check for argument:** If the user provided a spec file path as argument (e.g., `/lt-dev:vibe:build-plan docs/SPEC-onboarding.md`), use that file as the spec throughout this command. Otherwise, default to `SPEC.md` in the project root.
2. **Check the spec file exists**
   - If the spec file is missing, ask: "Keine SPEC.md gefunden. Soll ich helfen eine zu erstellen, oder einen anderen Dateinamen verwenden?" (substitute the resolved filename if an argument was given)

Complete implementation of the spec file (SPEC.md by default, or the file given as argument) from scratch.

### STEP 1: PLANNING

Read SPEC.md deeply and create **IMPLEMENTATION_PLAN.md**.

#### Implementation Order

**Follow this sequence:**
1. **Docker setup first** - Hot reload, DB UI, Mailhog
2. **Backend second** - Models, Services, Controllers + Initial User
3. **Generate types** - `pnpm run generate-types`
4. **Frontend** - Using generated types, no mock data
5. **Quality Assurance** - Lint + Build must pass
6. **Browser Testing** - Test with Chrome MCP using initial user

#### Package Manager

Detect from lockfile (`pnpm-lock.yaml` / `yarn.lock` / `package-lock.json`).
All examples use `pnpm` notation - adapt to detected package manager.
`pnpm dlx` → `npx` / `yarn dlx`.

All development runs in Docker.

#### Docker Check

If no `docker-compose.yml` exists in the project:
- Ask: "Kein Docker-Setup gefunden. Soll ich eines erstellen, oder möchtest du ohne Docker entwickeln?"
- If user chooses non-Docker: Skip Docker phases, use local `pnpm run dev` commands instead

#### Plan Structure (with checkboxes!)

```markdown
# Implementation Plan

## Phase 1: Docker Setup
- [ ] Create docker-compose.yml with hot reload
- [ ] API service (NestJS with volume mounts)
- [ ] Database service (MongoDB/PostgreSQL)
- [ ] DB UI (Mongo Express for MongoDB / Adminer for SQL)
- [ ] Mailhog for email testing
- [ ] Frontend service (Nuxt with hot reload)
- [ ] Verify all services start (`docker compose up -d`)

## Phase 2: Backend Foundation
- [ ] Database models
- [ ] Core services
- [ ] Controllers & endpoints
- [ ] Initial user migration (admin@test.local / Test1234!)

## Phase 3: Backend Features
- [ ] Feature A - Backend
- [ ] Feature B - Backend

## Phase 4: Types Generation
- [ ] Verify API running (`docker compose logs api`)
- [ ] Generate types (`pnpm run generate-types`)

## Phase 5: Frontend Integration
- [ ] Feature A - Frontend (with real API)
- [ ] Feature B - Frontend (with real API)

## Phase 6: Security Review
- [ ] Run `/security-review` for general security scan of branch diff
- [ ] Run `/lt-dev:backend:sec-review` on backend changes (nest-server specific)
- [ ] Fix Critical/Warning findings

## Phase 7: Quality Assurance
- [ ] Run lint (`pnpm run lint`)
- [ ] Fix lint errors
- [ ] Run build (`pnpm run build`)
- [ ] Fix build errors

## Phase 8: Browser Testing (Chrome MCP)
- [ ] Open app (http://localhost:3001)
- [ ] Login with initial user
- [ ] Test all features
- [ ] Fix discovered bugs
- [ ] Re-test after fixes

## Phase 9: Final Verification
- [ ] All features working
- [ ] No console errors
- [ ] Security review passed
- [ ] Lint passes
- [ ] Build passes
```

#### Docker Services Required

| Service | Port | Purpose |
|---------|------|---------|
| api | 3000 | NestJS Backend (hot reload) |
| app | 3001 | Nuxt Frontend (hot reload) |
| db | 27017/5432 | MongoDB or PostgreSQL |
| db-ui | 8081 | Mongo Express or Adminer |
| mailhog | 1025/8025 | SMTP + Web UI for emails |

Include: Architecture decisions, file structure, edge cases, testing strategy.

Guiding question for the plan: What's the cleanest, most maintainable way to build this?

---

### STEP 2: EXECUTION

#### Execution Rules

1. **Follow the order** - Docker → Backend → Types → Frontend → Security Review → QA → Browser Test
2. **Docker setup first** - Hot reload, DB UI, Mailhog before any code
3. **Initial user migration** - Create test user for browser testing
4. **No mock data** - Frontend always uses real backend API
5. **Checkbox after every task** - Mark `- [x]` immediately after completing
6. **Run to completion** - the run is done when all checkboxes are checked and browser testing passes

#### Turn endings

This command runs to completion without check-ins. A message without a tool call ends the turn and stops the run, so status notes and recommendations go in the same message as the next tool call, and work that does not depend on the user carries on; a finished plan or phase is the cue to start the next one. The run stops only at the questions this command defines (a missing spec file, the Docker question when no `docker-compose.yml` exists, the closing question on the Docker stack), when a step is blocked by something only the user can resolve (missing credentials, a spec ambiguity that changes what gets built), or before a destructive or irreversible action that needs confirmation.

#### Package Manager

Detect from lockfile (`pnpm-lock.yaml` / `yarn.lock` / `package-lock.json`).
All examples use `pnpm` notation - adapt to detected package manager.
`pnpm dlx` → `npx` / `yarn dlx`.

#### Workflow

```
Phase 1: Docker Setup
1. Create docker-compose.yml with all services
2. Note the stack's state before the run: docker compose ps -a (running, stopped, or no containers)
3. Verify: docker compose up -d && docker compose ps

Phase 2-3: Backend
1. Implement backend (models, services, controllers)
2. Create initial user migration (admin@test.local / Test1234!)
3. Docker rebuilds automatically (hot reload)
4. Mark checkboxes after each feature

Phase 4: Types
1. Verify API: docker compose logs api
2. Generate: pnpm run generate-types

Phase 5: Frontend
1. Implement using ~/api-client/ types
2. Mark checkboxes after each feature

Phase 6: Security Review
1. Run /security-review for general security scan of branch diff
2. Run /lt-dev:backend:sec-review on backend changes (nest-server specific)
3. Fix any Critical/Warning findings

Phase 7: Quality Assurance
1. Run: pnpm run lint
2. Fix all lint errors
3. Run: pnpm run build
4. Fix all build errors

Phase 8: Browser Testing (Chrome MCP)
1. Navigate to http://localhost:3001
2. Take snapshot to see page
3. Login with initial user (admin@test.local / Test1234!)
4. Test each implemented feature
5. Check console: list_console_messages
6. Fix any bugs found
7. Re-test until everything works

Phase 9: Final Verification
1. All features working in browser
2. No console errors
3. Security review passed
4. Lint passes
5. Build passes
6. ALL checkboxes marked [x]
```

#### Docker Commands

| Command | Purpose |
|---------|---------|
| `docker compose up -d` | Start all services |
| `docker compose logs -f api` | Watch API logs |
| `docker compose logs -f app` | Watch Frontend logs |
| `docker compose restart api` | Restart API |
| `docker compose ps` | Check running containers |
| `docker compose rm -fsv && docker compose down --remove-orphans` | Stop the stack; keeps the named volumes with the database |

#### Docker Stack After the Run

The stack Phase 1 starts is the project's own, started to verify, and a service with a restart policy comes back
on every Docker restart. At the end, and on an abort, it goes back to the state Phase 1 noted:

- **Running before Phase 1:** it keeps running.
- **Containers existed, stopped:** `docker compose stop`. Their anonymous volumes can hold the developer's older
  data, so they are never removed.
- **No containers before Phase 1:** ask when the completion criteria are met: "Soll der Docker-Stack weiterlaufen? Sonst stoppe ich ihn, die Datenbank bleibt erhalten.", and on an abort or when the user
  does not want it running, stop it with the command from the table above. That drops the containers, their
  anonymous volumes (holding nothing older than this run) and the network, and keeps the named volumes.

`docker compose down -v` deletes the database and runs only after the user's explicit yes. The full rule:
[`managing-dev-servers`](${CLAUDE_PLUGIN_ROOT}/skills/managing-dev-servers/SKILL.md) → "Docker resources,
worktrees and clones: remove exactly what you created".

#### Service URLs (Development)

| Service | URL |
|---------|-----|
| Frontend | http://localhost:3001 |
| API | http://localhost:3000 |
| API Docs | http://localhost:3000/api |
| DB UI | http://localhost:8081 |
| Mailhog | http://localhost:8025 |

#### Execution

- Work through phases **sequentially**
- Build **complete features**, not stubs
- Update IMPLEMENTATION_PLAN.md checkboxes **after each task**
- Use `generating-nest-servers` skill for backend
- Use `developing-lt-frontend` skill for frontend
- Make smart decisions **autonomously**

#### Initial User Credentials

```
Email:    admin@test.local
Password: Test1234!
Role:     admin
```

#### Browser Testing Commands (Chrome DevTools MCP)

**For direct browser testing and debugging, always use the Chrome DevTools MCP (`mcp__plugin_lt-dev_chrome-devtools__*`) unless the user explicitly requests otherwise.**

| Command | Purpose |
|---------|---------|
| `mcp__plugin_lt-dev_chrome-devtools__navigate_page` | Go to URL |
| `mcp__plugin_lt-dev_chrome-devtools__take_snapshot` | Get page elements |
| `mcp__plugin_lt-dev_chrome-devtools__fill` | Enter text in input |
| `mcp__plugin_lt-dev_chrome-devtools__click` | Click element |
| `mcp__plugin_lt-dev_chrome-devtools__list_console_messages` | Check for errors |
| `mcp__plugin_lt-dev_chrome-devtools__list_network_requests` | Debug API calls |

#### Completion Criteria

**The run is complete when:**
- All `- [ ]` in IMPLEMENTATION_PLAN.md are `- [x]`
- All features from SPEC.md are implemented
- Security review passed (`/lt-dev:backend:sec-review`)
- `pnpm run lint` passes
- `pnpm run build` passes
- Browser testing completed with Chrome MCP
- All bugs found during testing are fixed
- App works end-to-end (login → use features → logout)

Interruptions follow the Turn endings rules above.

Start with the planning, then carry the execution through to completed browser testing.

### Troubleshooting

| Problem | Lösung |
|---------|--------|
| `generate-types` fails | Check if API is running: `docker compose logs api` |
| Docker won't start | Check ports: `lsof -i :3000 -i :3001` |
| Lint errors | Run `pnpm run lint:fix` first, then re-run lint |
| Build fails | Check console output, often missing imports or type errors |
| API not responding | `docker compose restart api` and check logs |
