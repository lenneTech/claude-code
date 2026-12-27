---
description: End-to-end smoke test of the lt stack. Creates vendor-mode fullstack projects (Nuxt, Angular), validates them locally, deploys them through GitLab and TurboOps (dev and production), verifies both stages online, fixes base-repo errors and cleans up.
argument-hint: '[--name=<name>] [--frontend=both|nuxt|angular] [--domain=<smoke-domain>] [--group=<gitlab-group>] [--server=<turboops-server>] [--rounds=1] [--components-checked=<starter-sha>:<components-sha>] [--keep] [--skip-deploy] [--skip-cleanup]'
allowed-tools: Read, Edit, Write, Grep, Glob, Bash, Agent, AskUserQuestion, ToolSearch
disable-model-invocation: false
---

# Fullstack Smoke Test

> **Invocation policy.** Start this command only when the user asks for it explicitly
> (`/lt-dev:fullstack:smoke-test`) **or** when an orchestrating lt-dev command invokes it as a
> documented step — `/lt-dev:maintenance:maintain-stack` runs it as its Phase-4 release gate,
> and `/lt-dev:publish` runs it on `--smoke-test`. Never start it off your own initiative: it
> scaffolds a throwaway workspace and deploys it.
>
> This rule replaces a former `disable-model-invocation: true`, which left `maintain-stack`
> without the release gate its own description promises.

> **Effort policy.** No `effort` in the frontmatter: the command runs at the session's level, so a developer who
> raises effort for a risky smoke test gets it here too. This gate cannot run in an eval (it deploys real stages), so
> the decision rests on the work it consists of: in every lt-dev measurement of that work (Opus 5.5,
> `plugins/lt-dev/evals`, 2026-09-25), code review, planning and builds, the default `medium` reached the quality of
> `high` and `xhigh`, which took 1.3 to more than 3 times as long. Pin a level only when a measurement shows it adds quality.

**Why unrestricted `Bash`:** this command drives a full project lifecycle —
`lt` CLI, `docker`/`docker-compose`, `git`, `glab`, the TurboOps `turbo` CLI,
`mongosh`, `dig`, `ssh` and `curl` — through scaffold, deploy and cleanup; the
CLI surface is too broad and too dependent on what each phase discovers to
enumerate as individual patterns.

Runs the complete lifecycle of lt fullstack projects, from
`lt fullstack init` to a production TurboOps deployment and back. Every error
on the way counts as a **base-repo finding** (base repos = Grund-Repos): the fix
belongs in `nest-server` / `nest-server-starter` / `nuxt-extensions` /
`nuxt-base-starter` / `nuxt-base-components` / `ng-base` / `ng-base-starter` / `lt-monorepo` / `cli` /
`lt-dev` (uncommitted, current branch), not in the throwaway project. The goal:
a fresh project works without any rework, whichever frontend it has.

### Frontends: Nuxt and Angular by default, one of them on `--frontend`

Without the flag, or with `--frontend=both`, the run tests both frontend lines, each together with nest-server, in
two complete fullstack projects: one with a Nuxt app (nuxt-base-starter with a vendored
`@lenne.tech/nuxt-extensions`) and one with an Angular app (ng-base-starter with a vendored `@lenne.tech/ng-base`).
`--frontend=nuxt` runs only the Nuxt project, `--frontend=angular` (or `--frontend=ng`) only the Angular project.

| | Nuxt project | Angular project |
|---|---|---|
| `<name>`: folder, GitLab repo, TurboOps slug, swarm stacks | `--name`, default `lt-smoke-test` | the Nuxt name with `-ng` appended, `lt-smoke-test-ng` by default |
| `<domain>`: stage `production`; stage `dev` is `dev.<domain>`, each API `api.` in front | `<smoke-domain>` | `ng.<smoke-domain>` |

In every step below, `<name>` and `<domain>` stand for the project at hand. Steps without a mark apply to both
projects, and the Nuxt project follows every one of them exactly as written; a step marked **Angular project**
replaces or extends the Nuxt-specific text next to it for the Angular project only. The wildcard `*.<smoke-domain>`
also covers the Angular hosts (`api.dev.ng.<smoke-domain>` included, per RFC 4592), and `<name>-ng` keeps the
reserved `lt-smoke-test` prefix that `lt dev prune` sweeps.

**Both projects in one run.** One session drives both. Phases 1 and 2 run one project after the other: two builds and
two Playwright suites at once compete for the same machine, and a timeout caused by that load would look like a
finding. The first project's `lt dev down` comes before the second one's `lt dev up`; the later phases need its
folder, not its running stack. Phases 3 to 7 run side by side, each phase for both projects before the next,
because most of that time is waiting on pipelines and deploys and each project waits on its own. A finding in one
project does not stop the other. Its fix goes into the base repo that caused it and into every project it affects: a backend fix into both, a
frontend fix into its own. Frontend findings belong in `nuxt-extensions` / `nuxt-base-starter` or in `ng-base` /
`ng-base-starter`, backend findings in `nest-server` / `nest-server-starter`, whichever project showed them.

**Reference run:** 2026-07-17 (`lt-smoke-test`). Findings: duplicate unhead
version (SSR 500 in the built app), standalone-layout assumptions in the pnpm
pin contract tests of both starters, incomplete oxlint allow list, target-server
Traefik mismatch (see `deploying-to-turboops` Trap 5).

## Prerequisites (Phase 0 — verify each one strictly, do not assume)

| Check | Command |
|-------|---------|
| lt CLI linked globally | `lt --version` |
| glab authenticated on the team GitLab | `glab auth status --hostname <gitlab-host>` |
| TurboOps MCP reachable — hard prerequisite for Phases 3–7, no substitute | `list_workspaces` (MCP); on failure see "When the TurboOps MCP is missing" below |
| turbo CLI + login | `turbo whoami` — on "Unauthorized": `turbo login` (browser flow; the user token lands in `~/Library/Preferences/turboops-cli-nodejs/config.json`) |
| MongoDB running locally | `pgrep mongod` |
| mongosh installed (needed for DB cleanup) | `which mongosh` — otherwise `brew install mongosh` |
| Caddy daemon (lt dev) | `curl -s http://localhost:2019/config/` |
| DNS: apex + wildcard → target server IP | `dig +short <domain>` and `dig +short api.dev.<domain>` for the `<domain>` of each project the run covers — per RFC 4592 a wildcard `*.<smoke-domain>` also covers `api.dev.<domain>`, as long as no explicit intermediate record exists |

### When the TurboOps MCP is missing

The `turbo` CLI token is no substitute for the MCP. The TurboOps API accepts it only on its `/cli/*` routes (create
a project or stage, upload the compose file, mint a project token) and rejects it on every other route with
`CLI tokens cannot access this endpoint. Use /cli/* endpoints instead.` Without the MCP the run can therefore set no
stage ENVs and no service domain, cannot reach `exec_in_container` (Traefik label pass, log check, volume cleanup) and
cannot delete stages or the project. Observed 2026-10-20: the MCP failed at session start with `CONNECT_TIMEOUT`,
together with other MCP servers, while the TurboOps server itself answered in 0.1 s.

So when `list_workspaces` is missing or fails:

- Run Phases 1–2 anyway; local validation needs no TurboOps.
- Stop before Phase 3 and ask the user to reconnect the server (`/mcp` → `turboops` → Reconnect), together with the
  result of Phases 1–2. Continue with Phase 3 once `list_workspaces` answers.
- Create no GitLab or TurboOps resource before that: a project or stage made through the `/cli/*` routes alone is one
  this run cannot delete again, and a GitLab repo without its deployment is a leftover nobody needs.
- The same applies when the MCP drops later in the run: stop at the next MCP step, ask for the reconnect and resume
  there, instead of working around the step through the CLI API.

With `--skip-deploy` the MCP is not needed.

### Fixed assignment — record it once instead of asking every run

A team typically runs the smoke test against the same wildcard domain and the
same target server every time. Record this assignment once instead of asking
for it on each run:

```
A   *.<smoke-domain>   <server-ip>
```

| | |
|---|---|
| Domain | `<smoke-domain>` |
| Target server | Name + provider + IP, and the TurboOps server ID for the MCP calls |
| Workspace | TurboOps workspace ID |
| GitLab | `<gitlab-host>` — the self-hosted instance the throwaway repo is created on |
| Stages | Nuxt project: dev → `dev.<smoke-domain>` · production → `<smoke-domain>`; Angular project: dev → `dev.ng.<smoke-domain>` · production → `ng.<smoke-domain>` |
| API per stage | `api.` in front of each stage host, e.g. `api.dev.<smoke-domain>` · `api.ng.<smoke-domain>` |

> **Where the concrete values live.** Server addresses, TurboOps server and workspace IDs, the GitLab host
> and the real domain are infrastructure assignments. They therefore do **not** belong in
> this public marketplace, but in the internal one
> (`claude-code-internal` → `plugins/*/reference/lt-smoke-test-environment.md`).
> This document describes only the procedure.

**Run the `dig` check every time anyway.** Not out of distrust of the record, but
because a missing name otherwise only surfaces at the Let's Encrypt challenge. By
then the stage is already up, and the online check is worthless instead of red. If
the target server runs its own Traefik instance, Trap 5 from `deploying-to-turboops`
applies as well, after **every** deploy.

## Workflow

### Turn endings

This command runs to completion without check-ins. A message without a tool call ends the turn and stops the run, so status notes and recommendations go in the same message as the next tool call, and work that does not depend on the user carries on; waiting on a pipeline or a deploy means polling again, not reporting, and a base-repo fix is followed by the repeated step. The run stops only at the handoff points this command defines (a Phase 0 prerequisite the run cannot establish itself, such as the `turbo login` browser flow or a missing DNS record, an unreachable TurboOps MCP (after Phase 2, see "When the TurboOps MCP is missing"), and the Phase 8 report; when an orchestrating command invoked this one, the report returns to that caller, which carries on), when a step is blocked by something only the user can resolve, or before a destructive or irreversible action that needs confirmation. Deleting the throwaway resources this run created, and the leftovers of earlier smoke-test runs under the run's project names (a `-deletion_scheduled-` GitLab project, orphaned `<stack>_mongo_data` volumes), is part of the job, not such an action — Phase 7 must end with zero hits, earlier runs included.

### Phase 1 — Scaffold (vendor mode)

**Nuxt project:**

```bash
SMOKE_DIR="${LT_SMOKE_DIR:-$HOME/lt-smoke}"   # no fixed workspace path — differs per machine
mkdir -p "$SMOKE_DIR" && cd "$SMOKE_DIR"
lt fullstack init --name <name> --frontend nuxt --api-mode Rest \
  --framework-mode vendor --frontend-framework-mode vendor --noConfirm
cd <name> && git add -A && { git diff --cached --quiet || git commit -m "chore: lt dev URL blocks"; }
```

**Angular project:**

```bash
SMOKE_DIR="${LT_SMOKE_DIR:-$HOME/lt-smoke}"
mkdir -p "$SMOKE_DIR" && cd "$SMOKE_DIR"
lt fullstack init --name <name> --frontend angular --api-mode Rest \
  --framework-mode vendor --frontend-framework-mode vendor --noConfirm
cd <name>
test -f projects/app/angular.json                                            # ng-base-starter, not a Nuxt app
grep -q '@lenne.tech/ng-base' projects/app/src/core/VENDOR.md                 # the frontend core really is vendored
node "${CLAUDE_PLUGIN_ROOT}/scripts/ng-base-paths.mjs" projects/app --check   # tsconfig paths match the core
git add -A && { git diff --cached --quiet || git commit -m "chore: lt dev URL blocks"; }
```

The commit is skipped when there is nothing to commit: `lt fullstack init` may already have committed the URL
blocks, and a bare `git commit` would then fail the step with "nothing to commit".

The three checks run before anything else, because `lt fullstack init` only warns and continues in npm mode when
the frontend vendor conversion fails, and a CLI without the ng-base vendor conversion leaves no `src/core/` at
all. Either one is a `cli` finding; the run never goes on in npm mode. `ng-base-paths.mjs --check` exits 1 with
the missing, stale or wrong `paths` keys, which the CLI derives from the core's `ng-base.exports.json` (ng-base
22.2.0 on) or its `ng-package.json` files (up to 22.1.x).

### Phase 2 — Local validation (error ⇒ base-repo fix, then continue)

1. `lt dev up` → probe both URLs (`https://<slug>.localhost`, `https://api.<slug>.localhost/health-check`).
2. `lt dev test` — **all** Playwright E2E tests must pass (25/25 in the starter state of 2026-07). The test stack runs the **built** app, which is exactly where build-only errors show up (e.g. SSR 500 from a duplicate unhead version) that dev mode swallows.
   **Angular project:** every spec under the starter's `tests/e2e/` must pass or be skipped by a condition the
   spec itself declares. The `ssr-proxy-headers.spec.ts` tests skip under `lt dev test`
   (`test.skip(!!process.env['LT_DEV_ACTIVE'], …)`), because Caddy sets the forwarded headers itself; the starter's CI
   and the online check cover them. A failure, or a skip the spec does not declare, is a finding. The test stack builds the app
   into its own `NG_OUTPUT_DIR` and starts it through the `.output/server/index.mjs` shim that ng-base-starter's
   `scripts/build.mjs` writes, so a server that fails only when built shows up here as well.
3. `pnpm run check` — fully green including audit (0 vulns) and a **clean** lint (0 warnings; a flood of warnings in the vendored core means a gap in the starter's oxlintrc).
   **Angular project:** the app lints with `oxlint --type-aware` plus `eslint src`, and the vendored core sits
   in `projects/app/src/core/`; a flood of warnings from there means a gap in ng-base-starter's `.oxlintrc.json` or
   `eslint.config.js`.
3b. **Nuxt project:** the nuxt-base-components check (skill `maintaining-lt-stack`, recipes.md) against a fresh clone
    of nuxt-base-starter `main`, the state this project was scaffolded from. It runs in a temporary directory under
    `$SMOKE_DIR` that the step removes afterwards, never in `projects/app`: the copied components would otherwise
    ride along into the deploy. `lint`, `format:check` and `typecheck` exit 0 and the completeness comparison prints
    nothing; a red gate is a nuxt-base-components finding. The CLI copies only from GitHub `main`, so a fix there is
    checked with the recipe's local-copy variant.
    With `--components-checked=<starter-sha>:<components-sha>` the caller already ran this check green in the same
    run. Compare both with `git ls-remote https://github.com/lenneTech/<repo>.git main` for nuxt-base-starter and
    nuxt-base-components: both equal, skip the step and report it as checked by the caller with both SHAs; one
    moved, run it. A second full run within the hour exceeds GitHub's 60 API requests without a token (one run costs
    about 34), and the CLI then leaves entries out, exiting 1 from CLI 1.62.1 and 0 up to 1.62.0.
3c. **Page speed of the fresh project.** Every project starts with this page, so its values are the best any project
    will have. Build and measure in directories of its own, with an API address nobody answers: the landing page needs
    no API, and an empty database would otherwise send the visitor to the first-run setup.

    ```bash
    cd projects/app && LOG="$(mktemp)"
    # the project's .env says local: that builds the bug reporter in and switches indexing off
    export NUXT_PUBLIC_APP_ENV=production NUXT_SITE_ENV=production NG_PUBLIC_APP_ENV=production
    export NUXT_BUILD_DIR=.nuxt-speed NITRO_OUTPUT_DIR=.output-speed NG_OUTPUT_DIR=.output-speed
    pnpm run build && {
      NODE_ENV=production PORT=3901 NITRO_PORT=3901 \
        NUXT_API_URL=http://127.0.0.1:9 NUXT_PUBLIC_API_URL=http://127.0.0.1:9 NUXT_PUBLIC_SITE_URL=http://localhost:3901 \
        NG_API_URL=http://127.0.0.1:9 NG_PUBLIC_API_URL=http://127.0.0.1:9 NG_PUBLIC_SITE_URL=http://localhost:3901 \
        node .output-speed/server/index.mjs >"$LOG" 2>&1 & APP=$!
      for i in $(seq 1 30); do curl -s -o /dev/null http://localhost:3901/ && break; sleep 1; done
      node "${CLAUDE_PLUGIN_ROOT}/scripts/check-page-speed.mjs" http://localhost:3901/ \
        --min-mobile 90 --min-desktop 95 --min-accessibility 100 --max-kb 400; echo "page speed: exit $?"
      node "${CLAUDE_PLUGIN_ROOT}/scripts/check-page-speed.mjs" http://localhost:3901/auth/login; echo "login: exit $?"
      kill "$APP"
    }
    rm -rf .nuxt-speed .output-speed
    ```

    Both must exit 0; exit 3 means "not checked" and is no pass. `HTML, JS or CSS is not compressed` is always a
    finding. A performance score below its limit is measured once more when nothing else runs on the machine, and is a
    finding when it stays below; compression and KB do not depend on load. There is no limit for SEO, because
    `/auth/*` is `noindex` on purpose. Reference (2026-12-27): Nuxt 341 KB, Angular 272 KB, both
    100 / 100 / 100. Over 400 KB, first find what joined the start page; the limit is never raised to get past it.

    **Nuxt project:** the compression comes with `@lenne.tech/nuxt-extensions`, in the first release after 4.1.4 that has
    `htmlCompression`, once nuxt-base-starter pins it. `grep -rl htmlCompression projects/app/app/core` tells whether the
    vendored core has it. Without a hit this step is red, rightly: the fix is the release of nuxt-extensions and the
    starter that follows it, never a weaker check. **Angular project:** `src/server/compression.ts` of ng-base-starter.
4. Fix each finding right away in the matching base repo, in its local clone. The path differs per machine, so search for it (`find "$HOME" -maxdepth 5 -type d -name nest-server-starter -not -path '*/node_modules/*'`) or ask instead of guessing. Mirror the fix into every smoke project it affects and repeat the step until it is green. Commit nothing in the base repos, because the user reviews the changes.

### Phase 3 — GitLab

In the project root (`<name>`):

```bash
GITLAB_HOST=<gitlab-host> glab repo create <group>/<name> --private \
  --description "Temporärer Fullstack-Smoke-Test (wird gelöscht)"
# origin over HTTPS, whether or not the create above set a remote
if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin https://<gitlab-host>/<group>/<name>.git
else
  git remote add origin https://<gitlab-host>/<group>/<name>.git
fi
git config credential.helper '!glab auth git-credential'
git remote -v   # origin must name the HTTPS URL before Phase 5 pushes
```

`glab repo create` does not reliably set a remote: on 2026-11-09 it created the project and left the checkout without
`origin`, so Phase 5's `git push -u origin dev` would have failed, and a `git remote set-url` fallback had nothing to
change. HTTPS through glab's credential helper is the default, not a fallback: on the same day pushes through the SSH
agent were refused in several sessions (`communication with agent failed`), and a push that hangs on the agent stalls
Phase 5 without an error.

### Phase 4 — TurboOps (fully automated, no web UI step)

Everything runs through the TurboOps MCP and the CLI API (details and payloads:
skill `deploying-to-turboops`):

1. `create_deployment_project` (slug = `<name>`, customer lenne.Tech). Its response already carries the project's
   CI/CD token as `plainToken`, so no separate token has to be minted (verified in two smoke runs on 2026-10-11).
   Keep it for step 2: it is shown only once.
2. GitLab CI variables: `TURBOOPS_PROJECT` (plain) + `TURBOOPS_TOKEN` (masked, **unprotected**) via `glab variable set`.
   **`TURBOOPS_PROJECT` is the slug, not the project ID.** `scripts/turboops-guard.sh` compares it with
   `.turboops.json` (which carries the slug) and otherwise aborts `turboops-build`. The abort is correct: the
   images would go into one namespace while the other project would be deployed. The ID from
   `create_deployment_project` is not needed here.
3. `create_deployment_stage` ×2: `dev` (development, `dev.<domain>`, branch `dev`) + `production` (production, `<domain>`, branch `main`) on the target server; set the branch via `update_stage_settings`.
4. Upload the compose file with the MCP tool `upload_project_compose` (the project and the content of `docker-compose.yml`) → registers all 3 services on both stages (defuses the single-service trap before the first deploy).
5. `update_service_domain` per stage: `api` → `api.<stage-domain>` (the app runs on the stage root primary).
6. Set the stage ENVs **service-scoped** (`update_deployment_envs` with `serviceName`): mongo = `MONGO_INITDB_ROOT_USERNAME`, `MONGO_INITDB_ROOT_PASSWORD` (generated per run as hex, e.g. `openssl rand -hex 24`: base64 output, `lt server createSecret` included, contains `/`, and the driver rejects the URI with `Password contains unescaped characters` unless it is percent-encoded); api = `NODE_ENV` (develop/production), `NSC__BASE_URL`, `NSC__APP_URL`, `NSC__MONGOOSE__URI=mongodb://<user>:<password>@<stack>_mongo:27017/<db>?authSource=admin` (stack-qualified, with the credentials `lt deployment create` recommends), `NSC__BETTER_AUTH__SECRET`, `NSC__EMAIL__SMTP__*`, `NSC__EMAIL__DEFAULT_SENDER__EMAIL`, `SMTP_PORT`, `SMTP_REQUIRE_TLS`; app = `NUXT_PUBLIC_APP_ENV`, `NUXT_API_URL`, `NUXT_PUBLIC_API_URL`, `NUXT_PUBLIC_SITE_URL`, `NUXT_PUBLIC_API_PROXY=false`. The required list comes from the fail-fast guard in `projects/api/src/config.env.ts` (`REQUIRED_DEPLOYED_ENV_VARS`). `NSC__AI__ENCRYPTION_SECRET` is set only when `config.env.ts` has an `ai` block: the variable alone creates `config.ai`, and its presence switches on CoreAiModule with every `/ai/*` route on the stage while the local start runs without it (found in a smoke-test run on nest-server 12.8.6).
   - The Mongo root user is created only on an **empty** data directory, so it needs a fresh `<stack>_mongo_data`
     volume (Phase 7, step 5b removes leftovers of earlier runs). Credentials and URI with `authSource=admin` were
     tested on both stages on 2026-10-11.
   - `SMTP_REQUIRE_TLS=false` when the smoke SMTP host offers no STARTTLS: the deployed config demands TLS unless the
     variable is `false`, and the mail then fails with `Error upgrading connection with STARTTLS: 502 5.5.1` while
     the sign-up still answers 201.
   - TurboOps rewrites the host `<stack>_mongo` to the service's real name `<stack>_<hash>-mongo` at deploy time
     (`printenv` in the api container shows it); the bare stack name does not resolve. Write the URI with
     `<stack>_mongo` as above.
   - **Angular project:** the app service gets the `NG_*` set instead of the `NUXT_*` one, the list
     `lt deployment create` prints for an Angular app: `NG_PUBLIC_APP_ENV` (develop/production), `NG_API_URL`,
     `NG_PUBLIC_API_URL`, `NG_PUBLIC_SITE_URL`, `NG_PUBLIC_API_PROXY=false`. The SSR server reads them at request
     time, so the same image serves both stages. `NG_PUBLIC_SITE_URL` is mandatory here: Angular's SSR engine
     answers `400 Bad Request` to every host it does not know, and a stage domain becomes known only through this
     variable (or `NG_ALLOWED_HOSTS`). Any `NG_PUBLIC_APP_ENV` other than `production` makes the site noindex and
     switches the bug reporter on, so production gets exactly `production`.
7. `lt deployment create --noConfirm` in the project → commit `.turboops.json`.

### Phase 5 — Baseline deploys + online check

1. `git push -u origin dev` → watch the pipeline (test → turboops-build → deploy-dev) via `glab api`.
2. **Set `main` as a protected branch first**, otherwise `deploy-prod` never runs:
   ```bash
   GITLAB_HOST=<gitlab-host> glab api --method POST \
     "projects/<group>%2F<name>/protected_branches?name=main&push_access_level=40&merge_access_level=40"
   ```
   The template gates the production stage with
   `$CI_COMMIT_BRANCH == "main" && $CI_COMMIT_REF_PROTECTED == "true"`. This is deliberate,
   because a branch name is no authorization. Without protection the rule fails **closed**:
   the pipeline runs green, but the deploy job is missing entirely. That looks like a
   broken template and is the opposite. Protect first, then run
   `git branch main dev && git push -u origin main` → deploy-prod.
3. **Probe the real URLs after every deploy.** A green `--wait` does not prove reachability (Trap 5): app 200/302, `api.<domain>/health-check` 200, `/meta` commit == CI SHA, cert issuer Let's Encrypt.
   **Angular project:** a `400` from the app while its container is healthy is the SSR host guard:
   `NG_PUBLIC_SITE_URL` is missing on that stage or names another host (step 6 of Phase 4).
3b. **Sign-up deep check with a run-unique email** (e.g. `smoke-test+<runid>@lenne.tech`): orphaned `<stack>_mongo_data` volumes from earlier runs (see Phase 7, step 5b; they survive stage deletion) are reused by the new stack. A fixed test email then wrongly returns `400 Email already registered`, although the API is healthy.
    **The 201 does not prove that the mail went out.** The API answers `201` with `emailVerificationRequired: true`
    before nodemailer has sent anything. After the sign-up, check the api service logs for `Failed to send`
    (`docker service logs <stack>_<hash>-api` through `exec_in_container`, service name from
    `docker service ls --filter name=<stack>`) or the inbox. Observed 2026-10-11: 201 on the sign-up while the mail
    failed with a STARTTLS 502 (see Phase 4, step 6).
3c. **The API does not boot as `local`, and no auth link reaches its log.** In the api service logs of each stage
    (same route as 3b), the boot line reads `Configured for: develop` on dev and `Configured for: production` on
    production. `Configured for: local`, with or without `(requested: …)`, means the stage runs on the local block
    (public dummy secrets, open first-run setup, `GET /config`) and is a Critical base-repo finding, as is a
    restart loop with `has no block in src/config.env.ts` or `NODE_ENV is set but empty` (`deploying-to-turboops`
    Trap 9). After the 3b sign-up, the same logs carry no `[EMAIL VERIFICATION]` or `[PASSWORD RESET]` line:
    those links hold a live token and are printed only in the local environments.
3d. **Only production is indexable.** `curl -sI https://dev.<domain>/ | grep -i x-robots-tag` answers
    `noindex, nofollow`, and `https://dev.<domain>/robots.txt` disallows everything (`indexing disabled` in the
    Nuxt project's header line, `Disallow: /` in the Angular one); production answers `index, follow` or no
    `X-Robots-Tag` at all. An indexable dev stage is a base-repo finding: search engines list the customer's dev
    and test stages next to production. Found 2026-11-26 on the Nuxt project: `NUXT_PUBLIC_APP_ENV=develop` alone
    left the stage indexable, because nuxt-site-config judges by its own site environment, `production` in every
    build. nuxt-base-starter's `server/plugins/site-indexing.ts` derives it from the app environment since then,
    as ng-base-starter has done since 22.0.0.
3e. **Pages arrive compressed through the real proxy.**
    `node "${CLAUDE_PLUGIN_ROOT}/scripts/check-page-speed.mjs" https://dev.<domain>/ https://<domain>/` exits 0 (each
    stage after its own deploy). When Phase 2 step 3c was green and this is red, something between app and visitor
    removes the encoding. When the line shows `-> …/auth/…`, the start page was redirected and its HTML was not judged:
    create the first user (3b) and repeat.
4. 404 + `TRAEFIK DEFAULT CERT` ⇒ a server with its own Traefik: run the label pass from `deploying-to-turboops` Trap 5, and repeat it after **every** further deploy.

### Phase 6 — MR rounds (× `--rounds`)

Per round:
1. Feature branch from `dev` with a visible change (e.g. a badge `SMOKE-R<n>` with `data-testid="smoke-marker"` on the landing page).
   **Angular project:** the landing page is `projects/app/src/app/home/home-page.html`. Its route renders on
   the server (`RenderMode.Server` in `app.routes.server.ts`), so the `curl … | grep` check in step 3 sees the badge.
2. `glab mr create --source-branch … --target-branch dev` → wait for the green MR pipeline → `glab mr merge <iid> --auto-merge=false --remove-source-branch --yes`.

   **Merge only once the MR pipeline is green, and with `--auto-merge=false`.** `--auto-merge` is no
   guarantee: if `glab` finds no running pipeline when the command is issued, it reports
   `! No pipeline running on <branch>` and merges **immediately and ungated**. The tests then never
   checked the merge, although the command looks as if it waits. The run on 2026-09-01 did exactly
   that; on 2026-09-02, after a short wait, the same command waited for the green pipeline. The
   only difference was the timing between MR and command, so the run waits for the green pipeline
   itself and then merges without auto-merge, which leaves no race.

   Poll the **MR's** pipelines, not the branch's: the template's test jobs run `only:
   [merge_requests, dev, main]`, so pushing a feature branch creates no pipeline at all.
   The one to wait for is the `merge_request_event` pipeline on
   `refs/merge-requests/<iid>/head`, which `pipelines?ref=<branch>` never returns
   (verified 2026-09-28). Look only at pipelines with `source == "merge_request_event"`:
   for an MR from `dev` (step 4) the same endpoint also lists the `dev` branch pipeline,
   which would end the wait too early (observed 2026-10-11):

   ```bash
   st=none
   for i in $(seq 1 120); do
     st=$(glab api "projects/<id>/merge_requests/<iid>/pipelines" \
       | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{const p=JSON.parse(d).filter(p=>p.source==="merge_request_event")[0];console.log(p?p.status:"none")})')
     case "$st" in success|failed|canceled|skipped) break ;; esac
     sleep 15
   done
   [ "$st" = success ] && glab mr merge <iid> --auto-merge=false --remove-source-branch --yes || echo "MR pipeline: $st"
   ```

   A red, canceled or skipped MR pipeline is a finding (Phase 2 rule), not a reason to merge anyway.
3. Wait for the dev pipeline → label pass if needed → online check: marker via `curl -s https://dev.<domain>/ | grep SMOKE-R<n>` + `/meta` commit == new SHA.
4. MR `dev` → `main`: **never with `--remove-source-branch`, and switch the project default off before merging.**
   The GitLab project default "Delete source branch by default" sets `force_remove_source_branch=true` on the MR, and
   the merge would delete `dev`. Check the field and set it to `false` first:
   ```bash
   GITLAB_HOST=<gitlab-host> glab api --method PUT "projects/<id>/merge_requests/<iid>" -f remove_source_branch=false
   ```
   Then wait for the green `merge_request_event` pipeline as in step 2 and merge with
   `glab mr merge <iid> --auto-merge=false --yes` (no `--remove-source-branch`), wait for deploy-prod → label pass
   if needed → same online check on `<domain>`.

### Phase 7 — Cleanup (complete, in this order)

Phase 7 runs at the end of every run that does not pass `--keep` or `--skip-cleanup`: after a
green run, after a phase that failed and stopped the run, and with `--skip-deploy` too, where
only its local steps (4, 5, 7 for the local resources) apply. Each step runs for every project
of the run and removes what the run created under its `<name>`, so a failed run leaves no stack,
database or folder behind for the next one to trip over. A project that failed early is cleaned
up as well, not only the one that got further.

1. TurboOps: `delete_deployment_stage` ×2 (confirmName is required), then `delete_deployment_project` (cascades tokens/deployments; registry images belong to the project).
2. Check that the swarm stacks are gone from the server (`list_server_containers`); remove leftovers via `docker stack rm <stack>` (exec_in_container).
3. GitLab: `glab repo delete <group>/<name> --yes` — **this does not delete, it only schedules deletion.**
   GitLab renames the project to `<name>-deletion_scheduled-<id>` and keeps it during the
   delay period; `glab repo view <group>/<name>` then returns 404 and suggests success. The
   run on 2026-08-22 left such a project behind, and it was only noticed on the next day
   during a recount. So always remove it permanently, then search for leftovers. GitLab renames
   asynchronously: right after `glab repo delete` the permanent DELETE answers `404 Not Found` while
   `projects?search=` already lists the renamed project (two of three runs on 2026-10-11), and
   `202 Accepted` follows 10 to 30 seconds later. So repeat it until it is accepted, and only then search:
   ```bash
   for i in $(seq 1 12); do
     GITLAB_HOST=<gitlab-host> glab api --method DELETE \
       "projects/<id>?permanently_remove=true&full_path=<group>/<name>-deletion_scheduled-<id>" \
       && echo "accepted after attempt $i" && break
     sleep 10
   done
   # Check — must return 0 hits, including from EARLIER runs:
   GITLAB_HOST=<gitlab-host> glab api "projects?search=<name>"
   ```
   No `accepted` after two minutes is a failed cleanup step: read the last answer and report it, never move on
   to the search as if the project were gone.
   The search belongs in every run, not only for the current one: a project scheduled for
   deletion by an earlier run otherwise blocks the name and stays unnoticed.
   The search for the Nuxt project's `<name>` also lists `<name>-ng`. In a run that left the Angular project out,
   such a hit counts only when it is a `-deletion_scheduled-` leftover, which goes the same way; a live
   `<name>-ng` may belong to a run in another session and is reported, never deleted.
4. Local: `lt dev down` in the project, `lt dev test down` (if anything is left), delete the project folder, check the registry entry (`~/.lenneTech/projects.json`; `lt dev down` removes the Caddy block; clean orphaned entries via `lt dev prune`/registry check).
5. Local Mongo: `lt dev prune --noConfirm` also removes orphaned smoke-test DBs (reserved `lt-smoke-test` prefix) automatically since CLI 1.38.0; the same sweep also runs on every `lt dev up` of any project. Direct drop commands may be blocked by a hook policy. In that case do not work around it; prune is the canonical way.
5b. Server volumes: orphaned `<stack>_mongo_data` volumes remain after stage deletion and are reused by the next run. That is a data leak between runs, and the reason a fixed test email wrongly returns `400 Email already registered`. **They can be deleted through the TurboOps MCP, without SSH** (verified 2026-08-23): `exec_in_container` in a container with the Docker CLI and a read-write socket (on a deploy.party server the task container of the `deploy-party_api` service: pass its ID or full `deploy-party_api.1.<task>` name from `list_server_containers`, since the bare service name answers `No such container`), with `allowWrite: true` and `confirmHostname: <server-IP>`. Pass **the IP, not the server name**; a server name is rejected with "confirmHostname mismatch". First list with `volume ls --filter name=<name>`, then run `volume rm` on the two stack volumes. `exec_in_container` rejects `sh -c …` and every other shell wrapper, so pass one docker command per call instead of chaining them in a shell. An earlier version of this document claimed this was blocked by a blocklist and required SSH. That is not (or no longer) true: the command is classified as `needs-write` and runs with `allowWrite`. SSH remains the fallback when the MCP is unreachable.
6. `turbo logout` is not needed (the user login stays); the project's CI/CD token dies with the project.
7. Final check, for every project of the run: its four stage URLs must return 404/default cert again, `glab repo view` 404, the TurboOps project list without `<name>`, no `<name>` DBs, no `$SMOKE_DIR/<name>`.

### Phase 8 — Report

Final report: findings per base repo (with a summary of the uncommitted diff),
pipeline/deploy times, online verifications, open infrastructure
recommendations (e.g. Traefik migration of the target server). Base-repo changes
stay uncommitted for review.

The first line names the frontends the run covered (`Nuxt + Angular`, `Nuxt only` or `Angular only`), so a run
with one frontend is never read as the gate for both lines. Each finding and each online verification names the
project that showed it.

## Flags

- `--frontend=<both|nuxt|angular>` — frontends the run covers (default `both`): `both` runs a Nuxt and an Angular
  project, each with nest-server; `nuxt` runs only the Nuxt project, `angular` (alias `ng`) only the Angular
  project, which follows the steps marked **Angular project**.
- `--name=<name>` — name of the Nuxt project (default `lt-smoke-test`); the Angular project appends `-ng`.
- `--keep` — skip the cleanup (debugging); projects and stages stay up.
- `--skip-deploy` — phases 0–2 only (local validation), no GitLab/TurboOps; Phase 7 still removes the local projects, stacks and databases.
- `--skip-cleanup` — like `--keep`, but the report lists the remaining resources explicitly.
- `--rounds=<n>` — number of MR rounds per project (default 1; the reference run did 2).
- `--components-checked=<starter-sha>:<components-sha>` — the `main` commits of nuxt-base-starter and
  nuxt-base-components the calling command already checked green (Phase 2 step 3b skips while both are current).

## Related Skills / Commands

- Skill `deploying-to-turboops` — deploy contract, token API, compose upload, **Trap 5** (a server with its own Traefik).
- Skill `using-lt-cli` — `lt fullstack init`, `lt dev`, `--noConfirm` rule.
- Skill `validating-ci-pipelines-locally` — reproduce the pipeline locally before pushing.
- Skills `developing-lt-angular-frontend` and `ng-base-core-vendoring` — the Angular app and its vendored core, for
  the Angular project's findings.
- `/lt-dev:production-ready` — the in-depth release gate for real projects (not for the throwaway smoke test).
