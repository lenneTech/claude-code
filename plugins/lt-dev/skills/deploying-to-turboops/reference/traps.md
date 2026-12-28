# TurboOps Traps

The recurring failure modes of a TurboOps go-live, each with the symptom you actually see, the cause behind it, and the fix. Referenced from [SKILL.md](../SKILL.md).

### The image build fails long after every test went green

The Docker build is the LAST gate before a deploy, and it exercises things no
test touches. Two traps seen in the wild:

**`patches/` is not copied into the image.** The deps stage copies manifests,
`pnpm-lock.yaml`, `pnpm-workspace.yaml` and `.npmrc` — but `pnpm-workspace.yaml`
also references `patchedDependencies: patches/<pkg>.patch`, and pnpm reads those
files during install. Without them `pnpm install --frozen-lockfile` dies with
`ENOENT: … patches/<pkg>.patch`. Since those patches usually close CVEs, an
image built without them would not be what was tested anyway. Both starter
Dockerfiles copy `patches/` now — check for it when a project's Dockerfile
predates that.

**A migration step that never returns.** `migrate up` used to leave a GridFS
connection open, so the CLI printed "All migrations completed successfully" and
then hung forever. In a container entrypoint of the shape
`migrate up && node main.js` the server is never reached; in CI the job blocks
until its timeout. Fixed in `@lenne.tech/nest-server` — if a vendored core
predates the fix, `uploadFileToGridFS` is the place to look.

**Build the image locally before pushing a Dockerfile change.** Building the
deps stage reproduces the exact stage CI runs in under a minute. A pipeline
round trip to learn the same thing costs ten.

```bash
run="deps-probe-$(date +%s)-$$"
trap 'docker image rm "$run" >/dev/null 2>&1' EXIT
docker build --target deps -t "$run" -f projects/api/Dockerfile .
```

The tag gives the probe image a name to remove it by: an untagged build stays
behind as a dangling image nobody can tell apart from a peer session's (the
`managing-dev-servers` skill, section Docker resources, worktrees and clones).


These are empirically verified failures. The first two are **the same root cause
as above** seen through MCP tools that look right but skip the compose upload —
the CLI `--compose docker-compose.yml` path bypasses both.

### Trap 1 — `create_deployment_stage` (MCP) builds a SINGLE-service stage

The MCP `create_deployment_stage` tool takes only **one** `primaryDomain` and
registers only **that one** service into `stage.services`. Because no compose is
uploaded, TurboOps has only that single service to roll out — so a fullstack
project created this way rolls out **only `app`**; `api` and `mongo` are never
scheduled (`0/1 containers healthy`, a lone `Creating service <stack>_app` line).

There is **no MCP tool to add a service to an existing stage afterwards** —
`update_service_domain` only finds services already registered in the stage, so
it returns `Service "api" not found`.

**Fix:** don't repair it service-by-service. Just let a CI `turbo deploy
<stageSlug> --compose docker-compose.yml` upload the real compose — the server's
`syncServicesFromCompose` re-registers all three services and derives the
domains, turning the single-service stage multi-service. (Creating the stage in
the web UI is the equivalent manual alternative.)

### Trap 2 — MCP `redeploy_stack` / `repositoryUrl`-without-Git-creds build broken image refs

For `pipeline`-type projects, the MCP `redeploy_stack` tool (and a project
configured with a `repositoryUrl` but no Git credentials, so the server can't
read the repo compose) fall back to `generateFallback` and construct an image
reference like `registry.turbo-ops.de/<slug>-<sha>:<sha>` — **hyphen-joined,
without the `/api` or `/app` suffix**. That image does not exist, so the deploy
fails at the image-fetch step with `not found in registry`. This is the exact
signature described in [Root Cause + Fix](../SKILL.md#root-cause--fix-uploading-the-compose-is-what-makes-a-stage-multi-service).

**Fix:** roll the stage via the **CI deploy job with `--compose
docker-compose.yml`** (push the gating branch / re-run the pipeline job). The
uploaded compose resolves the per-service images (`.../api:<sha>`,
`.../app:<sha>`) correctly. Do **not** use MCP `redeploy_stack` for pipeline
projects.

### Trap 3 — MongoDB URI must use the full swarm service name

`NSC__MONGOOSE__URI` in the deployed stage must target
`mongodb://<stack>_mongo:27017/<db>` (stack-qualified), **not** the short
`mongodb://mongo:27017/<db>`.

The bare host does **not** produce a startup failure: it can resolve to a different
database, while the project's own stays empty. See "MongoDB URI" in SKILL.md.

**Verify it, do not assume it** (a green stage proves nothing here). The swarm services are named
`<stack>_<hash>-<svc>`, and TurboOps rewrites `<stack>_mongo` in the URI to `<stack>_<hash>-mongo`
at deploy time, so take the names from the running containers:

```bash
API=$(docker ps -q -f name=<stack>_ | xargs docker inspect -f '{{.ID}} {{.Name}}' | awk '/-api\./{print $1; exit}')
MONGO=$(docker ps -q -f name=<stack>_ | xargs docker inspect -f '{{.ID}} {{.Name}}' | awk '/-mongo\./{print $1; exit}')

# 1. Which mongo does the api actually reach?
docker exec "$API" printenv NSC__MONGOOSE__URI          # the host TurboOps wrote
docker exec "$API" getent hosts mongo
docker exec "$API" getent hosts <host from the URI>
#    The URI uses the short name, or the two resolve to different IPs → wrong database.

# 2. The decisive check — is YOUR mongo actually being used?
docker exec "$MONGO" \
  mongosh --quiet --eval 'db.adminCommand({listDatabases:1}).databases.forEach(d=>print(d.name))'
#    Only admin/config/local = your database is empty and the data is elsewhere.
#    (With root credentials set, add -u <user> -p <password> --authenticationDatabase admin.)
```

TurboOps itself rejects a bare database host.

**Before redeploying a stage that has not been deployed for a long time, run the check above.** If its own database is
empty or incomplete, do not redeploy yet: back up and move the data first, with the user's yes. Otherwise the stage can
come up without its data.

### Trap 4 — DNS must point at the server before the first deploy

Let's Encrypt issuance happens on deploy. If the root and `api.` records are not
resolving to the server yet, cert issuance fails and the stage comes up without
valid TLS. Create + verify DNS first, then deploy.

### Trap 5 — a green `--wait` does NOT prove external reachability (foreign-Traefik servers)

On a server whose Traefik was not set up by TurboOps, the deploy job goes green (`3/3 containers healthy`), but every
stage URL answers **404**. `--wait` checks container health only, it never performs an external HTTP probe.

**The tell is the 404, NOT the certificate.** This page used to describe the
symptom as "404 with `CN=TRAEFIK DEFAULT CERT`". That is one of two shapes, and
the smoke-test runs of 2026-09-01 and 2026-09-02 both hit the other one: a
**valid Let's Encrypt certificate for the exact host**, and a 404 behind it. The
ACME TLS challenge is answered at the entrypoint and does not need a router, so
the certificate can be issued while no route to the service exists. Reading the
certificate as an all-clear rules the trap out and sends you looking for the
fault in the project, where it is not. Probe the URL; treat any 404 on a stage
whose containers are healthy as this trap until proven otherwise.

**Root cause:** the server's own Traefik does not read the routing configuration TurboOps writes, so no router exists for
the stage. `reload_traefik_config` reports success and changes nothing.

**Fix:** a server-side matter, not one of the project: the server is moved to the Traefik that TurboOps provisions, with a
plan for whatever else it serves. Hand it to whoever administers the server. For lenne.Tech servers the diagnosis and the
interim steps are in the internal marketplace (`plugins/*/reference/lt-smoke-test-environment.md`).

**Verify-checklist addition:** after ANY deploy, curl the real stage URLs
(expect the app 200/302 and `GET api.<root>/health-check` 200 with a Let's
Encrypt issuer) — never trust the green deploy job alone.

### Trap 6 — a redeploy renames the services, a hand-edited Traefik config keeps the old names

Observed 2026-09-25 on a production stage whose Traefik config had been edited by
hand (an extra error-pages middleware on the app router): `redeploy_stack` with
`redeployCurrentImage` recreated the services under hash-prefixed names
(`<stack>_<hash>-api`, `<stack>_<hash>-app` instead of `<stack>_api`,
`<stack>_app`). The saved config still pointed at `http://<stack>_api:3000`,
Traefik could not resolve that name any more, and both domains answered 502 for
about five minutes while the stage reported every container healthy.

**Why it happens:** the stage's Traefik tab keeps a *saved* config next to the
auto-generated one. As soon as the two differ (any hand edit), the saved one is
what reaches the server, so the generator's new service names never arrive.
`reload_traefik_config` does not repair it either: it refuses to overwrite a
hand-edited config and only returns the diff. Whether a CI deploy renames
services the same way is unverified; the check below costs a minute either way,
so run it whatever path rolled the stage.

**Before and after every redeploy of a stage with a custom config:** open the
Traefik tab, "Vergleich anzeigen", and compare the
`services.*.loadBalancer.servers[].url` entries of the saved and the
auto-generated version. When the generated names changed, edit the saved config
(only those URLs, keep the custom middlewares) and "Speichern & Anwenden", then
curl both domains.

**When the stage is already down:** correct the service names in the saved config and "Speichern & Anwenden". If the UI
does not reach the server, the file is corrected on the host by whoever administers it.

**A hand correction in the file itself never lasts.** Every deploy rewrites
`/opt/traefik/dynamic/<stack>.yml` from the stage's config, and
`reload_traefik_config` writes the generated one (or refuses with
`hasCustomConfig` while a hand-edited saved config differs) — either way the file
on the host is overwritten silently. The emergency `sed` above buys minutes; the
saved config in the Traefik tab is the only place an edit survives.

### Trap 7 — `env_file: .env` in the compose the pipeline uses

TurboOps injects every service's environment itself (Env-Variablen tab, one scope
per service). A `.env` exists neither in the CI job nor on the host, and Compose
treats a missing `env_file` as an error while loading the file (`env file …/.env
not found`), so `docker compose build` in the image job fails before anything is
deployed. Keep `env_file` out of the deployed compose; for local runs use
`docker compose --env-file .env up` or a separate override file.

The same review catches the sibling mistake: Nuxt's Nitro server listens on
`PORT` / `NITRO_PORT`, default **3000**. `devServer.port: 3001` in
`nuxt.config.ts` applies to `nuxt dev` only, so a compose health check or
`expose` on 3001 marks a healthy app container unhealthy and points Traefik at a
closed port. Change the port in compose only together with a `PORT` env var on
the `app` service and the Traefik service URL.

### Trap 8 — moving a project to a new stage: domains belong to the STAGE, and backups do not come along

Two things a stage move (new stage, new server, renamed project) silently drops or
breaks, each one invisible until it matters:

**The app's domains go on the stage, never on the `app` service.** The main domain
and any old address that must keep working are the stage's primary domain and
alias (`update_stage_domains`, TurboOps 1.74.0+). Do **not** call
`update_service_domain` for the main service `app`: a service-level domain
*replaces* the stage domains in the generated Traefik config completely, so the
stage's primary and alias stop routing while the service domain works — which
reads like a DNS problem. `update_service_domain` is right only for the `api`
service (`api.<root>`, see Step 4). To undo a service domain set on `app`:
`update_service_domain` with `clear: true`, then `reload_traefik_config`.

**A new stage has no backup schedule.** Schedules belong to the stage, not to the
project, so the old stage's schedule does not move with the deployment. Read it
from the old stage (`list_backup_schedules`) and recreate it on the new one with
`create_backup_schedule` before the old stage is removed — otherwise the first
backup of the moved database is the one nobody configured.

### Trap 9 — a `NODE_ENV` the API's config has no block for

The API reads `NODE_ENV` from the stage's env, or from the image default (`ENV NODE_ENV=production` in the
runner stage). `src/config.env.ts` holds one block per value, and nest-server-starter's refuses to boot on a
value without a block or an empty one. Only an unset `NODE_ENV` means `local`.

| Symptom | Cause | Fix |
|---|---|---|
| API container restarts, log: `NODE_ENV='<x>' has no block in src/config.env.ts (known: …)` | The stage sets a value the config does not know (`development`, `staging` without a block) | Set a known block name, or add a block (`staging: deployedConfig('staging')`) and redeploy. Do not rename `NODE_ENV` to fit a block: libraries read the value themselves |
| API container restarts, log: `NODE_ENV is set but empty` | The deployed compose passes `NODE_ENV=${NODE_ENV}` and the host has no such variable | Write the value in the compose, or leave the key out for the image default |
| API runs, but its boot line reads `Configured for: local`, with `(requested: <x>)` for an unknown value or without it for an empty one | A project without the refusal fell back to the `local` block, which is meant for a developer machine only | Treat it as an incident: take the stage offline, add the block and the refusal from nest-server-starter's `src/config.env.ts`, rotate whatever the stage handed out |

After every deploy, the API's boot line `Configured for: <env>` names the stage's env, never `local`.

### CI completeness (mirrors `pnpm run check`)

A complete pipeline is not just lint + build. In addition to `lint`, `api:test`,
`app:test` (Playwright E2E), and `build`, it must also run:

- **Frontend unit tests** — `cd projects/app && pnpm run test:unit`.
- **An `audit` job** — `pnpm audit`, and it must **BLOCK**. This page previously said
  the opposite (`allow_failure: true` / `continue-on-error: true`), which directly
  contradicts the templates: `lt-monorepo`'s own `scripts/check-ci-consistency.mjs`
  carries a rule that FAILS a pipeline holding those flags, because they suppress
  every advisory including ones nobody has assessed yet. Following the old advice
  reddened the guard. Unresolvable advisories belong in `auditConfig.ignoreGhsas`
  (pnpm-workspace.yaml), one entry each with its rationale — that is what keeps a red
  audit meaningful.

This mirrors what `pnpm run check` covers locally. The current lt-monorepo
templates already include both; if an older project's pipeline is missing them,
add them.

