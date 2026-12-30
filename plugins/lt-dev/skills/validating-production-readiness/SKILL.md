---
name: validating-production-readiness
description: 'Production-readiness checklist for lenne.tech fullstack projects: nine pillars from configuration and secrets to runbook and rollback, each with file/line evidence and severity. Activates on "production ready", "produktionsreif", "Go-Live", "kann das live", or when a release must be gated before shipping. NOT for OWASP code-level security review (use the security-reviewer agent). NOT for npm dependency audits (use maintaining-npm-packages).'
user-invocable: false
---

# Validating Production Readiness

This skill is the **single source of truth** for the production-readiness gate in the lt-stack. Every consumer applies the same nine pillars, the same severity classification, and produces the same report block — so multiple runs across time can be compared.

> **Goal:** Decide, with evidence, whether the system is safe to deploy to production. Anything Critical is a hard blocker. Anything Major must be tracked. Minor findings are advisory.

## When to Use This Skill

| Caller | Phase | Trigger |
|--------|-------|---------|
| `/lt-dev:production-ready` | Phase 4 | Hard release gate |
| `lt-dev:production-readiness-orchestrator` | Phase 4 | Owns the audit + remediation loop |
| `lt-dev:devops-reviewer` | (cross-reference) | Cites this checklist when flagging deployment-relevant gaps |
| `/lt-dev:git:ship` | Before a promotion to production | The [go-live gate](reference/go-live-gate.md): security, performance and infrastructure |
| Manual user invocation | Pre-deploy | Final sign-off before tagging a release |

## Go-Live Gate

Every release to production passes a security check and a performance check of exactly the state that goes live, and an
infrastructure check (backup, restore, way back, reserve, alerts), whether or not the full audit below runs. Scope per
release, the three procedures and the evidence block for the release MR/PR:
[reference/go-live-gate.md](${CLAUDE_SKILL_DIR}/reference/go-live-gate.md). Read it before any promotion to a production branch or lane.

## Severity Classification

| Severity | Meaning | Effect on the release |
|----------|---------|------------------------|
| **Critical** | Loss of data, security breach, or undetectable downtime is plausible | **BLOCK** the release until fixed |
| **Major** | Operability is degraded; recovery requires manual intervention | Tracked finding; release may proceed only with explicit owner sign-off |
| **Minor** | Cosmetic, missing nice-to-have, or hygienic gap with no operational impact | Advisory only |

A pillar with even a single Critical finding makes the whole release **NOT READY**.

## The Nine Pillars

Each pillar lists the concrete checks to perform, the file paths to inspect, and the typical fix when the check fails.

### Pillar 1 — Configuration & Secrets

| Check | How | Severity if missing |
|-------|-----|----------------------|
| Env validation at boot | `projects/api/src/config.env.ts` (or equivalent) parses with class-validator / Valibot and crashes on missing required keys | Critical |
| `.env*` excluded from VCS | `.gitignore` covers `.env`, `.env.*`, **except** `.env.example` | Critical |
| `.env.example` exists & is current | All keys read by code are present with placeholder values | Major |
| Secrets are runtime-injected (not baked) | Production Dockerfile does NOT `COPY .env`; secrets come from CI vault | Critical |
| `NODE_ENV` taxonomy respected | `local` (development, also when `NODE_ENV` is unset), `e2e` (local tests), `ci` (pipeline tests), `develop` (dev server), `test` (customer staging — NOT a test env), `production` (live). A stage with a name of its own gets a block (`staging: deployedConfig('staging')`) instead of a renamed `NODE_ENV`, because libraries read the value themselves | Major |
| Every `NODE_ENV` has a block, none is empty | Each value a stage, compose file or CI job sets is a key of `config` in `src/config.env.ts`, no compose file passes `NODE_ENV=${NODE_ENV}` (an empty string on a host without it), the API image sets `ENV NODE_ENV=production`. `config.env.ts` refuses an empty value or one without a block, as nest-server-starter's does; otherwise the stage boots on the block for developer machines, visible in the boot line `Configured for: local` (with `(requested: <x>)` for an unknown value, without it for an empty one) | Critical |
| Per-env DB URI / database name | `nsc.mongoose.uri` ends with the env-specific DB (no shared "test" DB across envs) | Critical |
| Default-credentials guard | Production refuses to boot with `password === 'admin'` / `JWT_SECRET === 'change-me'` etc | Critical |

### Pillar 2 — Observability & Logging

| Check | How | Severity if missing |
|-------|-----|----------------------|
| Structured logs (JSON) in production | `pino-http` or NestJS Logger configured with JSON transport when `NODE_ENV=production` | Major |
| No `console.log` in shipped server code | `grep -nR "console\.log" projects/api/src` returns 0 (`console.error` for boot failures is acceptable) | Major |
| No auth link or token in deployed logs | No log line on `develop`, `test` or `production` carries a verification, reset or magic link, a session or access token, or a one-time code. A local-only line is gated on the config env **and** the raw `NODE_ENV` (both `local`, `ci` or `e2e`, `NODE_ENV` also unset, never empty), at every log level; nest-server is at 11.42.12 or later (below it prints its own verification and reset links on `develop` and `test`); no deployed stage sets `LT_LOG_AUTH_URLS=1` | Critical |
| Request ID / correlation ID | Middleware emits and propagates `x-request-id` to outgoing calls | Major |
| Error tracking wired up | Sentry (or equivalent) initialised on both API and App when DSN is set | Major |
| Metrics endpoint or APM | `/metrics` (Prometheus) OR APM agent (NewRelic/Datadog) instrumented | Minor |
| Frontend error boundary | Nuxt `error.vue` renders a useful message and reports to Sentry | Major |
| Log levels controlled by env | `LOG_LEVEL` env var read; defaults to `info` in prod, `debug` in dev | Minor |

### Pillar 3 — Health & Lifecycle

| Check | How | Severity if missing |
|-------|-----|----------------------|
| Liveness endpoint | `GET /health` (or `/meta`) returns 200 without DB dependency, suitable for k8s liveness probe | Critical |
| Readiness endpoint | `GET /ready` performs DB ping; returns 503 when DB is unreachable | Major |
| Graceful shutdown | NestJS `app.enableShutdownHooks()` enabled; in-flight requests drain before process exit | Critical |
| Frontend SSR health | `GET /` returns 200 in SSR with mocked-or-real backend; no unhandled rejections in server log | Major |
| Docker `HEALTHCHECK` declared | Production Dockerfile includes `HEALTHCHECK` instruction calling `/health` | Major |
| Process isolation | Container runs as non-root user (`USER node` or similar) | Major |

### Pillar 4 — Security Hardening

| Check | How | Severity if missing |
|-------|-----|----------------------|
| Helmet (or equivalent) on API | `app.use(helmet())` for REST mode; CSP set explicitly | Major |
| CORS allowlist | `cors.origin` is an explicit list, NOT `*` in production | Critical |
| HTTPS enforced | Reverse proxy / Nuxt config redirects http → https in production | Critical |
| Only the reverse proxy publishes ports | The production compose has no `ports:` besides the proxy's 80/443 (anything else `expose`, or bound to `127.0.0.1` under plain `docker compose` only: Docker Swarm, as on TurboOps, ignores the host IP and listens on `0.0.0.0`); Docker forwards published ports past host firewalls such as UFW, so from outside only 22, 80 and 443 may answer | Critical |
| Cookies secure | Better-Auth cookies have `secure: true`, `httpOnly: true`, `sameSite: 'lax'` (or stricter) in production | Critical |
| Rate limiting on auth | `@nestjs/throttler` (or equivalent) on `/auth/*`, `/forgot-password`, etc | Major |
| Role decorators on every route | class-level `@Roles` on every controller, `@Restricted` and `securityCheck()` on models, per backend-dev guidelines; a route without `@Roles()` on handler or class is public | Critical |
| Security check of the state that goes live | Done per [go-live-gate.md](${CLAUDE_SKILL_DIR}/reference/go-live-gate.md#security-check): full or delta scope, no open Critical or High finding | Critical |
| `pnpm audit` clean (or audit ladder exhausted) | Per `running-check-script` skill rules | Major |
| No secrets in client bundle | `grep -nR "JWT_SECRET\|MONGO_URI\|API_KEY" projects/app/.output/` returns 0 after build | Critical |

### Pillar 5 — Data Durability

| Check | How | Severity if missing |
|-------|-----|----------------------|
| Indexes for hot queries | All queries seen in load-test profiler (Pillar 6 / k6 phase) hit an index | Major |
| Migrations / seed scripts deterministic | `pnpm run migrate` is idempotent; replaying it on production data does not corrupt | Critical |
| Backup of database and uploaded files | A current successful run exists, stored apart from the live system, and covers every database and storage location (a system without data yet: the "First go-live" rule there); per [go-live-gate.md](${CLAUDE_SKILL_DIR}/reference/go-live-gate.md#infrastructure-check) | Critical |
| Restore tried | Restored once into an empty system, with date and time taken noted | Major |
| Backup strategy documented | `README.md` or `docs/runbook.md` describes backup cadence + restore drill | Major |
| No destructive migrations on boot | Server does NOT run `dropDatabase` / `dropCollection` on startup in production | Critical |
| Soft-delete or audit trail where data loss matters | Models flagged as critical have `deletedAt` / version trail | Minor |
| Connection retry / backoff | Mongoose connect uses exponential backoff, not infinite tight loop | Major |

### Pillar 6 — Resilience Under Load

The k6 results from the `running-load-tests-with-k6` skill feed directly into this pillar. Don't re-run k6 here — read the report block.

| Check | How | Severity if missing |
|-------|-----|----------------------|
| k6 load scenario PASSED | `tests/load/summary-load.json` thresholds all PASS | Critical |
| k6 baseline regression < 15% | p95 delta vs `tests/load/baselines/` within bounds | Major |
| No memory leak in soak (when run) | `summary-soak.json` shows flat memory at end | Major |
| Connection pool not exhausted | Mongoose log shows < 80% of `maxPoolSize` at peak | Major |
| Timeouts everywhere | All HTTP / DB calls have explicit timeouts (no infinite waits) | Major |
| Idempotency keys on critical writes | Payment / email / external write endpoints have idempotency-key handling | Major |
| AI models current (projects calling LLMs) | `ai-models.mjs check` (`maintaining-ai-models` skill) reports no model missing from the provider catalog and no shutdown within 90 days, or each such finding has a ticket; the scheduled CI check is set up | Critical for a missing model, Major otherwise |

### Pillar 7 — Deployment Hygiene

| Check | How | Severity if missing |
|-------|-----|----------------------|
| Dockerfile multi-stage | Builder + runtime stages; runtime image contains only built artefacts + prod deps | Major |
| Image base pinned and current | `FROM node:<x.y.z>-alpine@sha256:<digest>` (pinned by digest with the version in the tag, like the starter), not `node:latest`; not below the framework's `engines.node`; `node "${CLAUDE_PLUGIN_ROOT}/scripts/check-runtime-images.mjs" --dir <repo root> --branches` exits 0 (every image read, nothing above `info`; exit 3 means a deployed image went unread, which is not a pass). A digest hides its version and goes stale without a diff; image scanners do not see the libraries inside the `node` binary | Critical for a deployed runtime below a known-exploited fix or end of life, Major otherwise |
| `.dockerignore` complete | `.git`, `node_modules`, `tests/`, `.env*` excluded | Major |
| CI builds from main with tag | Tag-triggered pipeline builds the production image; never `latest`-only | Major |
| Build is reproducible | Lockfiles (`pnpm-lock.yaml`) committed; CI uses `--frozen-lockfile` | Major |
| Image scan in CI | `trivy` / `grype` / GitLab container scan stage exists | Major |
| Image size reasonable | Final image < 500 MB (alpine) / < 1 GB (debian-slim) | Minor |
| Build identity baked (drift detection) | Both images receive `APP_VERSION_COMMIT` (= CI commit SHA) as a build arg; `GET /meta.commit` returns the real SHA (not `unknown`) and the App `/app/admin/system` compares App vs. API to catch a partial / stale rollout | Major |
| Readable version (build number) | Both images receive `APP_VERSION_BUILD` (= CI pipeline counter) as a build arg; `GET /meta.version` and `/app/admin/system` show `<Major>.<Minor>.<Build>`; no release tool commits the version back into the repository | Minor |

### Pillar 8 — Runbook & Rollback

| Check | How | Severity if missing |
|-------|-----|----------------------|
| Runbook exists | `docs/runbook.md` (or equivalent) describes deploy, rollback, common incidents | Major |
| Rollback path documented | Tagged previous image is deployable in < 5 min | Critical |
| On-call ownership clear | README or runbook names the responsible team / Slack channel | Minor |
| Migration reversibility | Each migration has a documented rollback (or is annotated as one-way) | Major |
| Feature flags for risky changes | Risky paths gated by env var or runtime flag | Minor |
| Monitoring alerts configured | At least: API down, error rate > 5%, p95 > 1s, DB connection lost, disk full, backup failed or missing; each reaches a named person | Major |

### Pillar 9 — Page Speed & Web Vitals

Only for projects with public pages; an API or an app entirely behind a login records `n/a`. Rules:
`developing-lt-frontend` → `reference/performance.md`; scope and comparison values:
[go-live-gate.md](${CLAUDE_SKILL_DIR}/reference/go-live-gate.md#performance-check).

| Check | How | Severity if missing |
|-------|-----|----------------------|
| HTML, JS and CSS delivered compressed | `node "${CLAUDE_PLUGIN_ROOT}/scripts/check-page-speed.mjs" <url>...` against a stage or a local production build exits 0; exit 3 means a page went unchecked, which is not a pass. Pages with a session or a secret stay uncompressed on purpose | Critical |
| Lighthouse within the limits on every public page type | The same script with `--lighthouse --min-mobile 90 --min-desktop 95 --min-accessibility 100`, or against the values of the last release | Major |
| No layout shift on page changes | The E2E test from `performance.md` exists and is green; Lighthouse only measures the first load | Major |

## Audit Procedure

For each pillar, in order:

1. **Inspect** the listed files / configs / endpoints. Use `Read`, `Grep`, `Glob` only — no destructive Bash.
2. **Classify each finding** as Critical / Major / Minor with file:line evidence.
3. **Record the verdict per pillar** as `PASS` (no findings ≥ Major), `WARN` (Major only), `FAIL` (any Critical).
4. **Roll up the global verdict:** `READY` (all pillars PASS or `n/a`), `READY-WITH-NOTES` (≥1 WARN, 0 FAIL), `NOT-READY` (any FAIL).

A row the caller names as closed by a later phase of its own (`open (Phase 5)`) counts in no verdict until then. Without such
a caller an unchecked row is a finding of its severity.

## Remediation Loop (when called from production-ready command)

When called from `/lt-dev:production-ready`, the orchestrator attempts remediation for each Critical / Major finding:

| Finding type | Default fix |
|--------------|-------------|
| Missing `.env.example` key | Add the placeholder key with a comment describing the value |
| Missing `enableShutdownHooks` | Add to `main.ts` |
| Missing `helmet` / CORS allowlist | Add to bootstrap module |
| Missing `HEALTHCHECK` in Dockerfile | Add `HEALTHCHECK CMD wget -qO- http://localhost:3000/health || exit 1` |
| Missing rate limiting on `/auth/*` | Add `@Throttle` decorator with sane defaults |
| `console.log` in shipped code | Replace with NestJS `Logger` / `pino` instance |
| Missing index | Add `@Index` decorator + migration to backfill |
| Missing runbook | Scaffold `docs/runbook.md` from the runbook template |

If a finding cannot be auto-fixed (architectural change, missing infra access, business decision), classify it as **needs-human** and surface it in the report rather than guessing.

After every remediation pass, re-run the relevant pillar check.

## Report Block (canonical)

Every consumer ends Phase 4 with this block:

```
### Production Readiness Report

| Pillar | Verdict | Critical | Major | Minor | Auto-fixed |
|--------|---------|----------|-------|-------|-------------|
| 1. Configuration & Secrets | <PASS|WARN|FAIL> | <n> | <n> | <n> | <n> |
| 2. Observability & Logging | …
| 3. Health & Lifecycle      | …
| 4. Security Hardening      | …
| 5. Data Durability         | …
| 6. Resilience Under Load   | …
| 7. Deployment Hygiene      | …
| 8. Runbook & Rollback      | …
| 9. Page Speed & Web Vitals | …

Global verdict: <READY|READY-WITH-NOTES|NOT-READY>
Auto-fixed total: <n>
Needs-human findings: <n>
Blocking issues:
- <pillar/severity/file:line> — short description
```

## Related Skills

- **Code-level security:** `general-frontend-security` (frontend XSS/CSRF) and `lt-dev:security-reviewer` agent (OWASP-aligned diff review)
- **DevOps configuration:** `lt-dev:devops-reviewer` agent (Docker / Compose / CI/CD specifics)
- **Load resilience evidence:** `running-load-tests-with-k6` (k6 results feed Pillar 6)
- **Runnability gate:** `running-check-script` (must already be GREEN before this skill runs)
- **Server lifecycle for health checks:** `managing-dev-servers`
- **Dependency audits:** `maintaining-npm-packages` (npm vulnerability and update work, which this checklist only gates on)
- **CI evidence:** `validating-ci-pipelines-locally` (a green local pipeline run is one of the entry criteria)
- **Going live:** `deploying-to-turboops` (the deploy contract this checklist gates)
