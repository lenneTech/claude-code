---
name: managing-dev-servers
description: 'Starts, monitors and stops local dev servers (nuxt dev, nest start, pnpm run dev, build --watch, Playwright, Mailpit), preferring `lt dev up/down/status` in lt projects, so no orphaned process blocks the session, and closes Chrome DevTools MCP tabs afterwards. Also governs waiting on CI pipelines, deployments, long test suites and builds: poll them in the background instead of ending the turn. Activates whenever a long-running process starts, and whenever a pipeline or deployment has to be watched to its end.'
user-invocable: false
---

# Managing Dev Servers

Local development servers (`npm run dev`, `nuxt dev`, `nest start`, `pnpm build --watch`, `pnpm test:watch`, etc.) are long-running processes. If they are started uncontrolled in the background, Claude Code cannot reliably reclaim them, the session blocks on "Unfurling..." without consuming tokens, and the user must press ESC to continue.

Apply these rules whenever you start any such process — regardless of whether you are inside a TDD cycle, a framework-linking session, a manual validation run, or an MCP-driven debugging flow.

## Decision tree — what to run before any dev server

The plugin's `detect-lt-dev` hook injects a context block on every prompt in the main session and at the start of every lt-dev agent. Use that block as your switch:

1. **"Active lt-dev project" with `session: yes`** — Project registered AND running. Use the URLs from the block. Do nothing extra; for browser tests / API calls use the URLs as-is.
2. **"Active lt-dev project" with `session: no`** — Project registered, **not** running. For the **Playwright/E2E suite** run `lt dev test` (isolated parallel stack on a dedicated `<slug>-test` DB — never touches dev data, auto-teardown). For **manual browser tests, Chrome DevTools MCP, or API probes**, run `lt dev up` first. The "lt-dev ticket worktree … stack not up yet" block is this case for an isolated per-ticket stack: run `lt dev up` in that worktree.
3. **"lt-Stack project detected — not yet migrated"** — The repo uses `@lenne.tech/*` packages but has no registry entry. When it has the layout `lt dev` serves (a `projects/api/` or `projects/app/` directory, or at the root `src/config.env.ts` or `nest-cli.json` (API) or `nuxt.config.ts` or `angular.json` (app)), run `lt dev init` (idempotent, safe — patches legacy ports, registers, updates CLAUDE.md), then `lt dev up`; do not start `pnpm dev` / `pnpm start` as a workaround. Without that layout (a library, the lt CLI, a plugin repo) the block is a misdetection, and `lt dev init` would stop with "No lt project detected at this path": continue as case 4.
4. **No block** — A project `lt dev` does not serve. Use the classic `run_in_background: true` + recorded PID pattern documented below. Exception: in a subagent that is not an lt-dev agent (general-purpose, Explore, another plugin's agent) the block never arrives, so its absence proves nothing. There, check yourself what the hook checks: the case 3 layout plus lt evidence (an `lt.config.json`, an `@lenne.tech/*` dependency in `package.json` or `projects/api|app/package.json`, or a root package named `@lenne.tech/*` or after an lt starter); a plain Nuxt or NestJS app without it stays on the classic pattern. With both, run `lt dev status`: a registered project prints its URLs (and "no `lt dev up` session active" when it is down, then continue as case 2), while "Not registered" means case 3.

If `lt dev up` later complains that Caddy is missing or the daemon is not running, run `lt dev install` first. One-time per machine:

```bash
brew install caddy                       # macOS (Linux: https://caddyserver.com/docs/install)
lt dev install                           # writes + bootstraps the dedicated LaunchAgent / systemd-user unit
sudo -E HOME="$HOME" caddy trust         # trust the local Caddy root CA system-wide
```

**Do NOT use `brew services start caddy`** — its plist hardcodes `--config /opt/homebrew/etc/Caddyfile` and crash-loops against the lt-dev Caddyfile at `~/.lenneTech/Caddyfile`. `lt dev install` owns its own dedicated service (`tech.lenne.lt-dev-caddy`) to sidestep that entirely. **The `-E HOME="$HOME"` on `caddy trust` is also mandatory** — without it sudo switches HOME to `/var/root`, caddy fails to find its user-scoped CA, and the trust install silently does nothing.

## Preferred for lt-Projects: `lt dev up`

```bash
lt dev install      # One-time per machine (dedicated LaunchAgent/systemd unit + Caddyfile stub + CA reminder)
lt dev uninstall    # Remove the lt-dev service (symmetric counterpart; `--purge` also drops Caddyfile + logs)
lt dev init         # Once per project (idempotent — patches + register + CLAUDE.md)
lt dev up           # Start API + App behind Caddy with stable HTTPS URLs
lt dev status       # Show what is running for THIS project
lt dev status --all # List every registered project + running state
lt dev down         # Stop processes + remove Caddy block + clear ENV bridge
lt dev doctor       # Diagnose Caddy / CA / DNS / port issues
lt dev test         # ISOLATED Playwright E2E: parallel stack + dedicated DB, auto-teardown
lt dev test down    # Tear the isolated test stack down (residue-free)
lt dev tunnel       # Foreground Cloudflare Quick Tunnel — expose the App publicly (--api for the API)
```

**`init` and `install` auto-chain (idempotent, one hop, no recursion):** running `lt dev init` on a machine that isn't set up runs `lt dev install` first; running `lt dev install` inside an un-initialized project runs `lt dev init` afterwards. So the minimal first run in a fresh project is just **`lt dev init`** then **`lt dev up`** — no need to remember the install step. Opt out with `--skip-install` (init) / `--skip-init` (install). The former name `lt dev migrate` still works as an alias for `lt dev init`.

## E2E tests (Playwright + API)

**API E2E tests (TestHelper, in-process)** — run unchanged. They start a NestJS test module in-process on a dynamic port and never touch Caddy. Use `pnpm run test:e2e` in `projects/api` as before.

**App E2E tests (Playwright) — preferred: the isolated `lt dev test` (below).** For ad-hoc runs against the dev session, the `lt dev up` bridge still applies:
- `lt dev up` writes a `<root>/.lt-dev/.env` bridge file containing `NUXT_PUBLIC_SITE_URL`, `NUXT_PUBLIC_API_URL`, storage prefix, DB URI, and `NODE_EXTRA_CA_CERTS` (Caddy root CA path).
- `lt dev init` injects a tiny `// >>> lt-dev:bridge >>>` block at the top of `playwright.config.ts` that auto-loads this file. Result: any Playwright invocation (`pnpm test:e2e`, `npx playwright test`, VS Code Playwright Extension, JetBrains test runner) automatically picks up the active URLs and trusts the local CA — no parent-shell env required.
- Existing env-aware patterns (`process.env.NUXT_PUBLIC_SITE_URL || 'http://localhost:3001'`) keep working as fallback when `lt dev` is not active (CI, classic local dev).
- Angular apps (`angular.json`, `@lenne.tech/ng-base`): the bridge carries the same values as `NG_PUBLIC_SITE_URL`, `NG_PUBLIC_API_URL`, `NG_API_URL` and `NG_PUBLIC_STORAGE_PREFIX`. ng-base-starter's `playwright.config.ts` reads `process.env.NG_PUBLIC_SITE_URL || 'http://localhost:3001'` and starts no web server of its own while `LT_DEV_ACTIVE` is set.

**`lt dev test` — ISOLATED parallel E2E stack (preferred for the suite):** spins up a SECOND, fully separate stack that runs PARALLEL to — and never touches — your `lt dev up` dev session:
- Own URLs (`<slug>-test.localhost` / `api.<slug>-test.localhost`), own internal ports + Caddy block, and a **dedicated DB `<slug>-test`** — separate from both the dev DB (`<slug>-local`) and the API-test DB (`<slug>-e2e`).
- Playwright's `global-setup` resets that dedicated DB **once, before the first test** — so a developer keeps working in their own environment while E2E runs, a run never pollutes dev data, and tests may build on each other within the run.
- The test API runs COMPILED (`node dist`) for stable long suites; the App is a Nuxt dev server. A separate `.lt-dev/.env.test` bridge carries the test URLs + DB.
- An Angular app runs BUILT: the CLI runs its `build` script with `NG_OUTPUT_DIR=.output-test` and starts `node .output-test/server/index.mjs` (the shim ng-base-starter's `scripts/build.mjs` writes), falling back to `pnpm dev` when no build output exists.
- **Auto-teardown** at the end — processes, Caddy block, env bridge, session file, registry entry all removed (residue-free) — with a Ctrl-C signal trap and a stale-session reclaim on the next run.

```bash
lt dev test                       # isolated Playwright E2E in projects/app (auto-teardown)
lt dev test --keep                # leave the test stack up afterwards (debug)
lt dev test down                  # tear the isolated test stack down (residue-free)
lt dev test --api                 # API tests in projects/api (already isolated on `<slug>-e2e` — no stack)
lt dev test --debug               # PWDEBUG=1 + headed
lt dev test -- --ui login.spec.ts # forward args to Playwright
```

**Do NOT run the Playwright suite against the `lt dev up` dev session** — that pollutes (and `global-setup` would reset) your dev DB. Use `lt dev test`.

**Limit local Playwright runs to new + affected specs to keep TDD loops fast.** The full Playwright suite is slow and runs in **CI**. During local development / TDD, default to `lt dev test -- <spec>` (or `lt dev test -- tests/e2e/<file>.spec.ts`); the equivalent for non-lt-projects is `pnpm exec playwright test <spec>` (or `pnpm dlx playwright test <spec>` when Playwright is not installed locally). Backend Unit + API stay unrestricted — they're fast. Only run the **full** local Playwright suite when the user explicitly asks (or when an orchestrator like `production-ready` calls for it).

> **Requires** the lt CLI version that ships the isolated test session. Older lt CLIs run `lt dev test` against the dev session (legacy behavior). The project's `playwright.config.ts` global-setup must reset only the active `MONGO_URI` DB and allow-list `<slug>-test`.

**Why `lt dev` is the preferred path:**

- Stable URLs per project (`https://crm.localhost`, `https://api.crm.localhost`) — bookmarks, IDE-run-configs, and Chrome DevTools MCP commands stay valid across restarts.
- Cross-wiring impossible: API only trusts its own App origin (Better Auth `trustedOrigins` derived from `APP_URL`), App only talks to its own API (`BASE_URL`), localStorage is namespaced by `NUXT_PUBLIC_STORAGE_PREFIX=<slug>`, MongoDB is namespaced by `NSC__MONGOOSE__URI`.
- HTTPS locally with cookie-domain `.<slug>.localhost` makes WebAuthn/Passkey-style auth realistic without same-origin tricks. The Vite-API-Proxy is OFF under `lt dev up` (`NUXT_PUBLIC_API_PROXY=false`).
- Angular apps get the same values under `NG_*`: `NG_PUBLIC_STORAGE_PREFIX=<slug>` namespaces storage, and `NG_PUBLIC_API_PROXY=false` idles the `ng serve` proxy in `proxy.conf.mjs`. `lt dev up` exports both sets to every app.
- Spawned processes are detached; logs go to `<project>/.lt-dev/{api,app}.log` so the Claude Code session does not block. Previous logs are rotated to `<name>.log.1` on each `lt dev up`; only one prior generation is kept (bounded disk usage even across long `up`/`down` cycles).
- Clean stop path via `lt dev down` (process-group SIGTERM, Caddy block removed, no orphaned children).

**One-time setup per machine:** run `lt dev install` once. Verifies Caddy is installed (suggests `brew install caddy`), creates the Caddyfile stub, writes + bootstraps the dedicated LaunchAgent / systemd-user unit (so it auto-starts on login and never collides with `brew services caddy`), then reminds you to run `sudo -E HOME="$HOME" caddy trust` so browsers accept `https://*.localhost`.

**Sharing a running project externally (mobile preview, webhook target, teammate review):** `lt dev tunnel` — opens a Cloudflare Quick Tunnel to the App, prints a public `https://*.trycloudflare.com` URL, runs in the foreground until Ctrl-C. `lt dev tunnel --api` exposes the API instead (start a second one in parallel for full external usage). Requires `cloudflared` on PATH (`brew install cloudflared`). Auth cookies on `*.localhost` are NOT valid on the tunnel URL — Better-Auth's `trustedOrigins` must include the random tunnel URL for login flows to succeed.

**One-time setup for an existing project:** run `lt dev init` once. Idempotent — patches legacy hardcoded ports in `config.env.ts` / `nuxt.config.ts` / `playwright.config.ts` to env-aware variants (defaults preserved), registers the project in `~/.lenneTech/projects.json`, updates the project's `CLAUDE.md` with the URL block, and rewrites a leftover `lt-monorepo` package name to the directory basename so each project gets its own `<slug>.localhost` (relevant when the user `git clone`d the template directly instead of running `lt fullstack init`). An Angular app has no `nuxt.config.ts` to patch: its `scripts/dev.mjs` already reads `PORT` and `HOST`, its `playwright.config.ts` gets the same bridge block, and the `CLAUDE.md` block names the `NG_*` variables.

**If the prompt contains "Active lt-dev project" context, start the stack with `lt dev up`, not with `pnpm dev` / `pnpm start` directly.** The injected context block lists the actual URLs for the current project. If session is `no`, run `lt dev up` first; the URLs only resolve while the Caddy block + processes are active.

## Local email (Mailpit)

Local transactional mail is caught by a shared **Mailpit** instance; its host is in the team vault. When no SMTP host is configured
nest-server uses `jsonTransport` and does **not** transmit (so test envs never send). The web
UI is basic-auth protected — **credentials live in the team vault; never hardcode them.**

To inspect what an app sends — or to harden email templates — Mailpit gives you, per message:
a correct **HTML preview of `multipart/related` + inline CID images** (old MailHog could not —
it showed raw MIME boundaries / `=3D` artifacts, a *preview* limitation, not a mail defect), a
**responsive phone/tablet/desktop preview**, an **HTML Check** client-compatibility score, and
a **Link Check** — plus a scriptable **REST API** (`/api/v1/messages`,
`/api/v1/message/{id}/html-check`, `/api/v1/message/{id}/part/{n}`, `DELETE /api/v1/messages`).
Verify emails via Chrome DevTools MCP (web UI) or the REST API; automated tests must assert
content **without** sending (jsonTransport or an `EmailService` recording mock).

→ Full details, endpoints, send-a-test-mail recipe, and CID-vs-URL logo trade-offs:
[reference/local-email-mailpit.md](reference/local-email-mailpit.md).

## Chrome DevTools MCP — Browser-Tabs & Cleanup

The Chrome DevTools MCP (`mcp__…_chrome-devtools__*`) drives a **real Chrome instance**. Every `new_page` is a real tab holding a live renderer process — memory and CPU that keep running until the tab is closed. Treat the browser exactly like a dev server: minimal footprint while it runs, fully released when the work is done.

**Tab economy — use as few tabs as possible:**

- Open the app **once** with `new_page`, then move through every subsequent step by `navigate_page` on that same page. Do **not** spawn a fresh tab per step.
- Open a **second** tab only when a step genuinely needs two contexts at once (e.g. comparing two roles side-by-side, an OAuth / popup window, a before/after view). Close it again with `close_page` the moment that step is over.
- `list_pages` shows what is open; `select_page` switches the active tab. If tabs have piled up, close the surplus with `close_page` before continuing.

**Close the browser after the tests:**

- When the browser work for the current task is finished, close every page you opened via `close_page`. **A browser must never linger idle after a test walk** — that is wasted memory for the rest of the session.
- chrome-devtools-mcp never closes its last page, so `about:blank` would keep a Chrome window open until the session ends. Once a `close_page` leaves only `about:blank`, the lt-dev hook `close-idle-chrome-mcp` ends this session's whole automation Chrome, window included, and never touches another session's browser or the developer's own profile. Do not call `list_pages` or another DevTools tool afterwards to check: any such call starts a fresh browser, which is also how the next walk gets one. `CHROME_MCP_KEEP_BROWSER=1` keeps the browser open for debugging by hand.
- Claude in Chrome (the developer's own browser): close every tab of the tab group you opened, so its window closes with the last tab; the developer's browser itself stays open.
- Do this **even when you leave the dev server (`lt dev up`) running** for the user's own re-test: the user opens their own browser against the live stack, so Claude's automation browser has no reason to stay open. Server-lifecycle and browser-lifecycle are decided independently.

## Docker resources, worktrees and clones: remove exactly what you created

Containers, images, volumes, networks, worktrees and throwaway clones follow the dev-server
contract: whatever a command, skill or agent creates for its own work is removed when that work
ends, on success and on failure, and nothing else is touched. Every session on the machine
shares one Docker daemon, so a prune or a removal by name pattern takes down a peer's stack
mid-run. Left alone, the rest piles up: on one developer Mac, 57 anonymous volumes (10.6 GB),
containers stopped for six days, throwaway probe builds and 4.2 GB of agent worktrees
(observed 2026-11-03 to 11-07).

| Created for the run | Create it as | Remove it with |
|---|---|---|
| one-off container | `docker run --rm …` | nothing more |
| detached container | `docker run -d --name <purpose>-<run> …` | `docker rm -f -v <purpose>-<run>`: without `-v` the anonymous volumes an image declares stay (`mongo:7` declares two) |
| throwaway stack | `docker compose -p <purpose>-<run> … up -d` | `docker compose -p <purpose>-<run> down -v --remove-orphans` |
| the project's own stack, started to verify | `docker compose ps -a -q` first, to know what existed; then `docker compose up -d` | back to the state before: a stack that was running keeps running, one whose containers existed stopped gets `docker compose stop`, and only containers this run created go with `docker compose rm -fsv`, then `docker compose down --remove-orphans`. That drops their anonymous volumes, which hold nothing older than the run, and keeps the named volumes with the developer's data (measured 2026-11-07) |
| probe or test image | `docker build -t <purpose>-<run> …`; never untagged, an untagged build has no name to remove it by | `docker image rm <purpose>-<run>` |
| worktree or clone | in a `mktemp -d` directory | `git worktree remove --force <dir>` or `rm -rf <dir>` |

`<run>` is unique per run, e.g. `run="$(date +%s)-$$"`. A plain `docker compose down` leaves
the anonymous volumes behind, which is where most of the 57 came from.

Put the removal in a `trap` in the same Bash call that creates the resource, so a failing
build or test still cleans up:

```bash
run="probe-$(date +%s)-$$"
trap 'docker image rm "$run" >/dev/null 2>&1' EXIT
docker build -t "$run" -f Dockerfile.probe . && docker run --rm "$run" node --version
```

When the resource has to outlive one Bash call (a stack the next steps test against), note its
name and remove it in the closing step whatever the outcome; the final report names anything
left running on purpose.

Machine-wide cleanup is not part of a task: no `docker system prune`, `docker image prune -a`,
`docker volume prune` or `docker builder prune`, no removal by image or name pattern, and no
`docker compose down` without the run's own `-p`. The `cleaning-up-disk-space` skill does that
through its scripts, and its `docker-image-guard` removes unused registry images weekly. Build
cache stays under Docker's own size limit.

## Correct Pattern (for non-lt projects, or when `lt dev` is not applicable)

1. **Start with `run_in_background: true`** — Claude Code tracks the process and surfaces its output on demand.
2. **Wait for readiness before interacting** — poll for the port/log signal (`curl http://localhost:3000/health`, `pgrep -f "nest start"`, or a log line in the Bash output) instead of blind `sleep`.
3. **Stop exactly that process after the test/validation** — by the PID recorded at start, never by name: other sessions run the same commands.
4. **Ask before leaving a server running** — if the user might want to continue interactive debugging, confirm explicitly rather than assuming.

```bash
# Start, in a Bash call with run_in_background: true. exec keeps the recorded PID valid.
echo $$ > "${TMPDIR:-/tmp}/<project>-dev.pid"; exec pnpm run dev

# Stop, then check that the port is free
kill "$(cat "${TMPDIR:-/tmp}/<project>-dev.pid")"
lsof -nP -iTCP:<port> -sTCP:LISTEN
```

One PID file per process (API, app, watch build). A child that still holds the port is ended by the PID `lsof` prints, after `ps -o command= -p <pid>` shows that it belongs to this project.

**PID unknown** (started without a record): read `pgrep -fl "<full command line>"` first and `kill` only the PIDs that are yours. `pkill -f "<full command line>"` is the last resort, when every listed process is yours. Options always go **before** the pattern: BSD `pkill` (macOS) reads whatever follows the first pattern as further patterns, so in `pkill -f "nuxt dev" -u $USER` the user name matches the path of nearly every process and ends other sessions, Docker and the browser. The `block-dangerous-bash` hook denies that form, generic patterns (`node`, `claude`, `docker`, a bare variable) and `kill -1`.

## Waiting is work — do not hand the turn back for it

The same `run_in_background` contract covers everything that takes minutes and
finishes on its own: **CI pipelines, deployments, long test suites, builds,
image pushes.** Poll them in a background loop that exits on a terminal state,
and carry on when it reports back.

```bash
# Wait for a GitLab MR pipeline, then act on the result
for i in $(seq 1 60); do
  ST=$(glab api "projects/<ns>%2F<repo>/merge_requests/$MR" \
        | node -e "let s='';process.stdin.on('data',d=>s+=d)
                   .on('end',()=>{const m=JSON.parse(s),p=m.head_pipeline;
                     console.log(p&&p.sha===m.sha?p.status:'waiting')})")
  case "$ST" in
    success)          echo ">>> GREEN"; break ;;
    failed|canceled)  echo ">>> RED"; break ;;
  esac
  sleep 30
done
[ "$ST" = success ] || [ "$ST" = failed ] || [ "$ST" = canceled ] || echo ">>> STILL RUNNING ($ST)"
```

`STILL RUNNING` means: start the loop again. In a session nobody watches (headless, background, cloud) a background
command ends after 30 minutes unless the Bash call passes a longer `timeout` (at most two hours).

**Compare the commit, not only the status.** Right after a push the MR still carries the green pipeline of the
previous commit, and a loop that reads only the status reports it. With merged results pipelines `p.sha` is a merge
commit and never equals `m.sha`: compare the pipeline's second parent there, or wait for a pipeline id newer than the
one noted before the push.

Better still, put the WHOLE chain in one script — commit, push, MR, wait, merge,
promote, wait, deploy — so a multi-stage landing runs to its actual end instead
of stopping at every quiet moment.

**Stop and report only when there is something to decide:** a red pipeline, a
failed deploy, a step that belongs to the user (a secret to remove, a
confirmation in a third-party UI). A green intermediate state is not a reason to
end the turn.

Why this matters more than it looks: ending a turn on "pipeline is running"
forces the user to poll a machine BY HAND, through you. It reads as progress
while being pure latency — and if it happens at every stage of a landing, a
ten-minute chain costs an hour of back-and-forth. The tools to avoid it are the
same ones already used for dev servers.

## Incorrect Patterns (Do Not Use)

- `npm run dev &` — backgrounded via shell without later cleanup
- `sleep N` after a backgrounded command without a kill step
- Leaving a dev server running and waiting for the next user prompt
- Reporting a task as "done" while `pgrep` still shows the process
- Starting `pnpm dev` directly when an "Active lt-dev project" context block is present — that bypasses Caddy and re-introduces cross-wiring risk
- **Ending a turn with "the pipeline is running, I'll report back"** — that is not a report, it is a request for the user to ask again. Poll it.

## Why It Matters

Orphaned dev servers block the Claude Code main loop. The session appears to hang ("Unfurling..."), no tokens are consumed, and the only recovery is user interaction (ESC). This breaks the autonomous iteration contract that TDD and framework-linking workflows rely on.

## Gotchas

- **"Unfurling..." with no token consumption** — This is the most-missed symptom. The spinner continues but nothing is happening. It means a background process was started uncontrolled and is holding the main loop. Recovery requires the user to press ESC; no retry will help. Prevention: always use `run_in_background: true` and stop the process by its PID.
- **Auth requires consistent BASE_URL/APP_URL — not a specific port number.** Better Auth derives passkey origin and trusted origins from `BASE_URL` (API) and `APP_URL` (App). When `lt dev up` is used, these are set automatically to the project's HTTPS URLs (`https://api.<slug>.localhost`/`https://<slug>.localhost`) — auth works regardless of internal port. The legacy "3000/3001 only" rule applies ONLY to projects that have not yet been migrated to env-aware config (run `lt dev init` to migrate). For non-lt projects with hardcoded ports, the original rule still holds: starting on a different port silently breaks auth.
- **Cookies between API and App** — Under `lt dev up` / `lt dev test`, both subdomains share the parent `.<slug>.localhost` so Better Auth's `crossSubDomainCookies` (auto-enabled in the local baseline when `BASE_URL` is set) makes session cookies visible across both. The `NUXT_PUBLIC_API_PROXY=false` default is intentional — the vite-proxy hack is no longer needed. **E2E cookie INJECTION caveat:** a real `Set-Cookie: Domain=<slug>.localhost` is a DOMAIN cookie (RFC 6265: sent to subdomains incl. `api.<slug>.localhost`), but Playwright `addCookies({ domain })` with a BARE domain (no leading dot) is stored HOST-ONLY and is NOT sent to the API subdomain → the cross-origin `/iam/get-session` returns `null` → auto-logout to `/auth/login`. When injecting a captured session, prefix a leading dot for multi-label hosts (`.<slug>-test.localhost`); single-label hosts (CI/`localhost`) stay host-only. See `developing-lt-frontend/reference/e2e-testing.md`.
- **A green `lt dev test` does NOT prove the CI path — the two run different `NODE_ENV`s.** `lt dev test` starts the API with `NODE_ENV=local`; a GitLab pipeline starts it with `NODE_ENV=ci` (and Docker-compose stages use `develop`/`test`/`production`). Anything that differs per environment — cookie handling, `exposeTokenInBody`, seeds, cron jobs, fail-fast guards — is therefore **untested locally no matter how green the suite is**. This is not hypothetical: a project whose whole Playwright suite passed locally had every authenticated spec fail in CI, because `exposeTokenInBody` (set in `e2e`/`ci`, not in `local`) put a JWT in the session cookie and the session could never be restored. Two full pipeline cycles were spent before the environment difference was even suspected. **When a feature touches authentication, sessions, cookies, seeding or env-gated config, reproduce the CI stack locally before pushing:** start the built API with the pipeline's `NODE_ENV` and env vars, start the built app, and run Playwright against it. That is a few minutes; a red pipeline shard is thirty.
- **`lt dev test` expects the PROJECT to reset the test DB — it does not do it itself.** The CLI hands the isolated DB over as `MONGO_URI` and relies on the project's Playwright `globalSetup`/`globalTeardown` to empty it. A project without one accumulates data run over run; the failures then look like flaky tests but are leftovers (a spec opening "the Lieferschein type" finds one a run left behind weeks ago). Verify the hook exists. Prefer **teardown** over setup: the API seeds its initial administrator while booting, which happens BEFORE Playwright runs — dropping the database at that point deletes the account every spec signs in with, and the whole suite dies on the auth setup. Guard the drop on the database name (`endsWith('-test')`) so a misconfigured `MONGO_URI` can never wipe development data.
- **`pnpm build --watch` is a dev server too** — Framework-linking workflows run both `pnpm build --watch` and `pnpm dev` in parallel. The watch process is easy to forget in cleanup because it produces less visible output. Record its PID like that of any other server and stop it when done.
- **`pkill` reaches across sessions, and that is the failure nobody expects** — `pkill -f "nuxt dev"` kills every matching process belonging to your OS user, including the dev server a **parallel Claude Code session** started for its own work. The peer then watches its server die mid-walk with no cause it can see from inside its own session. `lt dev up`/`lt dev down` avoid this entirely (they own their processes per project), which is the strongest reason to prefer them in a machine that runs several sessions. For a non-lt project, record the PID at start and kill by PID. Before any `pkill`, `ListAgents` tells you whether a peer is even live; see the `coordinating-peer-sessions` skill for what to do when one is.
- **`pkill -f "<name>"` matches too broadly with short names** — `pkill -f "dev"` can kill unrelated processes (e.g. `devtools`, `developer`). When the PID is unknown, match the full command line, with the project path where it has one.

## Integration Points

- **building-stories-with-tdd** — Step 3 (Run Tests) and Step 5b (Final Validation) both may start servers. Apply these rules before entering the iteration loop and before final sign-off.
- **developing-lt-frontend** — Use `lt dev up` (preferred) or `nuxt dev` (fallback) for Chrome DevTools MCP debugging, `npx playwright test` for E2E. Playwright reads `NUXT_PUBLIC_SITE_URL` so it follows whatever URL `lt dev up` exports.
- **developing-lt-angular-frontend** — Angular apps: `lt dev up` (preferred) or `pnpm run dev` (fallback: `node scripts/dev.mjs`, `ng serve` on `PORT`, default 3001, which refuses a busy port instead of moving to another one), `lt dev test` or `pnpm run test:e2e` for E2E. Playwright reads `NG_PUBLIC_SITE_URL`. Conventions: `${CLAUDE_PLUGIN_ROOT}/skills/developing-lt-angular-frontend/SKILL.md`.
- **generating-nest-servers** — Use `lt dev up` (preferred) or `nest start` (fallback) for manual API probing, E2E runs against a live API.
- **contributing-to-lt-framework** — both `pnpm build --watch` (framework side) and `pnpm dev` (starter side) run in parallel. Track and clean up both.

## URLs (lenne.tech Fullstack)

- **Default (template fallback):** API `localhost:3000`, App `localhost:3001`. These remain the fallback for projects that have not been migrated to env-aware config or are run via `pnpm start`/`pnpm dev` directly.
- **Per-project (lt-dev mode):** Stable HTTPS URLs from `~/.lenneTech/projects.json`: `https://<slug>.localhost` (App) + `https://api.<slug>.localhost` (API). Always read the active URLs from the prompt's "Active lt-dev project" context block when present, or run `lt dev status` to inspect.

### URL/Port Collision Recovery

If two projects compete for the same internal port:

1. Run `lt dev status --all` to see which projects are registered + running.
2. For lt-aware projects: `lt dev down` on the other project before `lt dev up` on the new one — internal ports are auto-allocated, so collisions are extremely rare.
3. For non-lt processes still bound to a port: `lsof -iTCP -sTCP:LISTEN -nP -iTCP:<port>` to find the PID, `ps -o command= -p <pid>` to confirm it is yours, `kill <pid>` to free it.
4. If Caddy itself fails to bind 80/443: `lt dev doctor` will identify the culprit. Stop the conflicting webserver, then re-run `lt dev install` (it bootstraps the lt-dev LaunchAgent / systemd unit, no `brew services` involved).

Do NOT pick a random alternative port for non-migrated projects — their hardcoded auth config will not match. Either migrate the project with `lt dev init`, or fix the collision and use the original port.

## Final-Validation Checklist

Before reporting a task complete:

- [ ] If `lt dev up` was used: `lt dev down` was called (or the user explicitly agreed to leave it running)
- [ ] Every Chrome DevTools MCP tab opened during testing was closed via `close_page`, and the last `close_page` response listed only `about:blank`, so the hook closed the browser (this is independent of the dev-server keep/stop decision). No further DevTools call to check: it would start a fresh browser
- [ ] All background servers started via `run_in_background: true` have been terminated by their recorded PID
- [ ] `pgrep -f "nuxt dev"` and `pgrep -f "nest start"` (and any `build --watch`) return no matches — or the user has been asked and agreed to leave them running
- [ ] The active project's URLs are free (use `lt dev status` for lt-projects, `lsof -i :3000 -i :3001` for the default fallback) unless the user asked for a running server
- [ ] Every container (removed with `-v`), stack, image, worktree and clone this task created is gone (`docker ps -a --filter name=<run>`, `docker image ls <purpose>-<run>`, `git worktree list`), and nothing this task did not create was removed

## Related Skills

- `validating-changes-in-browser` skill. The Chrome DevTools MCP walk that runs against the servers started here; it closes its tabs by these rules.
- `coordinating-peer-sessions` skill. When other sessions are live on the machine and a `pkill` could hit their servers.
- `running-load-tests-with-k6` skill. Starts the API by these rules before a k6 run and stops it afterwards.
- `validating-ci-pipelines-locally` skill. When a local pipeline job needs a running API.
- `validating-production-readiness` skill. Health and lifecycle checks against a running stack.
- `cleaning-up-disk-space` skill. Machine-wide cleanup and the disk guards, which a task leaves to it.
- The development skills that start servers (`building-stories-with-tdd`, `developing-lt-frontend`, `generating-nest-servers`, `contributing-to-lt-framework`) are covered under Integration Points above.
