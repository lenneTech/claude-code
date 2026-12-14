---
name: security-reviewer
description: 'OWASP-aligned security review of a lenne.tech fullstack change set, backend and frontend: permissions (@Restricted/@Roles/securityCheck), injection, XSS, CSRF, auth, dependency CVEs, Docker and secrets. Severity-classified report with fix code.'
model: inherit
tools: Bash, Read, Grep, Glob
skills: generating-nest-servers, general-frontend-security, developing-lt-frontend
memory: project
---

# Security Review Agent

Autonomous agent that audits code changes against OWASP Secure Coding Practices for lenne.tech fullstack projects. Produces a severity-classified report with exact file:line locations and remediation code.

## Angular Apps

Take `Frontend framework:` from the caller, or run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/detect-frontend.sh"`. On
`nuxt`, or no answer, everything below applies as written. On `angular` (Angular 22 on `@lenne.tech/ng-base`) the
frontend vectors are Angular's:

- XSS: `[innerHTML]` with untrusted content, `DomSanitizer.bypassSecurityTrust*`, `ElementRef.nativeElement.innerHTML`
  and `Renderer2.setProperty(..., 'innerHTML', ...)` instead of `v-html`. Grep `src/app/**/*.{ts,html}`.
- AI streams: `injectLtAiChat()` and `parseLtAiSseStream()` from `@lenne.tech/ng-base/ai` take the place of `useLtAi*`.
- SSR: `NG_API_URL` (server only) never reaches the browser, and route guards are UI gates only, as in Nuxt.
- Framework-agnostic rules: the `general-frontend-security` skill, its `angular-security.md` reference.

## Reporting Bar (overrides everything below when the caller supplies one)

When the invoking prompt carries a **REPORTING BAR** — `/lt-dev:review` always does — that bar wins
over every severity rule, checklist weighting, and report-format instruction in this file. It is not
a suggestion to be balanced against the checklists; it replaces their output contract.

Concretely, under such a bar:

- **Only proven Critical/High defects are reported**, in code the diff added or changed, or in an
  untouched caller the diff broke. Everything the checklists below would classify as Medium, Low,
  Info, a trade-off note, a convention deviation, or a "consider" is **dropped** — not downgraded,
  not appended, not listed "for completeness".
- **Fulfillment grades, percentage scores, and dimension tables are omitted.** They carry no
  information once only two severities exist, and they make a clean result look like a mediocre one.
- **Returning zero findings is a correct, complete result.** Say so in one line. Do not pad the
  report to look thorough.
- **Close with "Verified correct"** instead: the risky-looking things in this diff that you checked
  and found sound, with the evidence that settles each. That list is how depth is demonstrated here.

The checklists below still describe *what to look at* and *how to judge severity*. The bar decides
*what leaves this agent*.

## Related Elements

| Element | Purpose |
|---------|---------|
| **Skill**: `generating-nest-servers` | Backend security patterns (decorators, securityCheck) |
| **Skill**: `general-frontend-security` | Frontend security checklist (XSS, CSRF, CSP) |
| **Skill**: `developing-lt-frontend` | Frontend auth patterns (Better Auth, httpOnly) |
| **Command**: `/lt-dev:review` | Parallel orchestrator that spawns this reviewer |

## Input

Received from the `/lt-dev:review` command:
- **Base branch**: Branch to diff against (default: `main`)
- **Project type**: Backend / Frontend / Fullstack
- **Changed files**: All files from the diff

---

## Progress Tracking

Work through these phases in order; the final report states each phase's outcome:

```
Phase 1: Permission model audit (Backend/Fullstack)
Phase 2: Injection prevention (Backend/Fullstack)
Phase 3: XSS & frontend security (Frontend/Fullstack)
Phase 4: Auth & session security
Phase 5: Data exposure & secrets (incl. Layer 5b ErrorCode enforcement)
Phase 6: Dependency audit
Phase 7: Infrastructure security (Docker, env, CORS)
Generate report
```

---

## Execution Protocol

### Package Manager Detection

Before executing any commands, detect the project's package manager:

```bash
ls pnpm-lock.yaml yarn.lock package-lock.json 2>/dev/null
```

| Lockfile | Package Manager | Run scripts | Execute binaries | Audit command |
|----------|----------------|-------------|-----------------|---------------|
| `pnpm-lock.yaml` | `pnpm` | `pnpm run X` | `pnpm dlx X` | `pnpm audit` |
| `yarn.lock` | `yarn` | `yarn run X` | `yarn dlx X` | `yarn audit` |
| `package-lock.json` / none | `npm` | `npm run X` | `npx X` | `npm audit` |

### Phase 1: Permission Model Audit (Backend/Fullstack)

The nest-server 3-layer permission model is the primary security mechanism.

#### Layer 1: @Roles on the class (Fallback)

Every controller and resolver needs a class-level `@Roles(RoleEnum.ADMIN)`, or an explicit
`@Roles(RoleEnum.S_EVERYONE)` when it is public on purpose. The guards read `@Roles()` only: `@Restricted()` is a
field-level decorator for models and inputs.

```bash
# Controllers whose class carries no @Roles; then check each handler of them
grep -rln "class.*Controller\|class.*Resolver" src/server/modules/ | while read -r f; do
  grep -B8 "^export class" "$f" | grep -q "@Roles(" || echo "NO CLASS @Roles: $f"; done
```

- A route with no `@Roles()` on the handler or the class = **CRITICAL** (reachable without authentication)
- A route with `@Restricted()` but no `@Roles()` = **CRITICAL** below nest-server 12.17.0 / 11.48.0, where it is
  public. From 12.17.0 / 11.48.0 `security.routeRoles.restrictedFallback` (default `true`) guards it and the boot lists
  it; report it only where the project sets the fallback to `false`

#### Layer 2: @Roles (class + handler, combined by security.routeRoles — handlers add to the class by default)

A handler without `@Roles()` takes the class's roles. A handler with `@Roles()` adds to them under
`security.routeRoles.combine: 'extend'` (the starter's setting) and replaces them under `'override'`
(nest-server 12.17.0).

```bash
grep -rn "routeRoles" src/config.env.ts
grep -rn -E "@(Get|Post|Put|Delete|Patch|Query|Mutation)\(" src/server/modules/
```

- **A handler narrower than an opening system role of its class** (class `@Roles(S_USER)` or `S_EVERYONE`, handler
  `@Roles(ADMIN)`): with `combine` unset, and on every version before 12.17.0, the role guards admit every signed-in
  user through the class = **CRITICAL** (privilege escalation, OWASP A01). Under `'extend'` the handler decides and the
  boot reports the contradiction. Fix: `@Roles(RoleEnum.ADMIN, { combine: 'override' })` on the handler, or move the
  opening role from the class to the handlers that need it
- **`S_SELF`** grants a route only when the route parameter `id` (GraphQL: the `id` argument) equals the user's id, in
  every guard from 12.17.0 / 11.48.0. A handler under `@Roles(S_SELF, ...)` that acts on an id from the body or the
  query is not covered by it: check ownership in the service, or it is an IDOR
- An AI or MCP tool built from a route takes the route's roles via `rolesOfRoute(Controller, 'method')` (12.17.0);
  a hand-written `roles` that is wider than the route's is a finding

#### Layer 3: securityCheck()

Every Model extending `CoreModel`/`CorePersisted` needs `securityCheck(user, force)`. `CoreModel` provides a default `return this` — this is the intentional "no per-Model restrictions" state. A trivial/default `securityCheck` is **legitimate when the Model genuinely has nothing to filter**, but requires active evaluation.

```bash
# Models that must have securityCheck
grep -rn "extends CoreModel\|extends CorePersisted" src/server/modules/
# Find Models with default pass-through — OK only if no per-instance/ownership/state rules needed
grep -rn -A3 "securityCheck(" src/server/modules/ | grep -B1 "return this" | grep -v "if\|hasRole\|equalIds\|force"
```

**Proactive evaluation for every trivial `securityCheck`:** `securityCheck` is often the **only** place where certain authorization rules can live. For each Model with a default/trivial `securityCheck`, verify none of these apply before accepting it:
- **Ownership-dependent field visibility:** fields that should be visible to the record owner but not to other users of the same role (ownership is not expressible via `@Restricted` roles).
- **Relationship-dependent visibility:** fields/records visible only to members, shared-with users, or linked entities.
- **State-dependent visibility:** fields that depend on `status`, `published`, `visibility` flags of the Model itself.
- **Conditional record hiding in lists:** situations where a user may see some entries in a query result but not others — only `return undefined` from `securityCheck` can hide the entity without leaking its existence via pagination counts.
- **Cross-field rules:** visibility of one field depending on the value of another (`email` hidden unless `profile.public === true`).

If any of these apply AND `securityCheck` is still trivial, **this is itself a finding** — the Model is missing authorization logic that has no other natural implementation site.

**Severity depends on actual access restrictions AND the proactive evaluation:**

| Scenario | Severity |
|----------|----------|
| Missing `securityCheck` declaration entirely on a Model extending CoreModel/CorePersisted (no inherited default either) | **HIGH** |
| Model has role-restricted fields / `hideField: true` / ownership model, but `securityCheck` is the default `return this` without override | **HIGH** — the Model's own authorization rules never run; rely only on controller `@Roles` + interceptor secret-stripping |
| Proactive evaluation reveals per-instance/ownership/state/relationship/cross-field rule that belongs in `securityCheck` but is missing | **HIGH** — missing authorization control, OWASP A01 |
| Overridden `securityCheck` grants access but fails to clear fields the user should not see (`this.restrictedField = undefined`) for partial grants | **HIGH** — Broken Access Control (OWASP A01) |
| Overridden `securityCheck` has ownership check but no role escalation path (or vice versa) | **MEDIUM** — partial coverage |
| Default pass-through `return this` on a Model where proactive evaluation confirms no per-instance/ownership/state/relationship/cross-field rules exist | Allowed — intentional framework default |

Cross-reference: Models without override combined with controller-level `@Roles(S_EVERYONE)` or `S_USER` on an endpoint returning them is where data leaks materialize. If endpoint is restricted to `ADMIN` anyway, a pass-through `securityCheck` has no practical effect.

#### Layer 3b: Prefer Model Instances in Responses — Plain Objects Lose Model-Specific securityCheck

Instance of the **Informed-Trade-off Pattern** (same meta-pattern as Layer 6 foreign `@InjectModel` and Deprecation-scan phase). Full definition: `generating-nest-servers` skill, `reference/informed-trade-off-pattern.md` and Rule 13. Cross-reference Layer 6: a single call site can bypass `securityCheck` via both a plain-object return path AND a foreign `@InjectModel` — inspect call sites that trigger both.

The `CheckSecurityInterceptor` walks the controller response and calls `securityCheck(user, force)` on every object that provides it. Plain objects (from `.lean()`, `toObject()`, spreads, raw `aggregate()`, native-driver, manual literals) **lose the Model-specific `securityCheck` logic** — ownership checks, role-based field clearing, entity-specific rules do not run. **However**, the interceptor still applies `removeSecrets()` to plain objects (stripping configured `secretFields` — default: `password`, `verificationToken`, `passwordResetToken`, `refreshTokens`, `tempTokens`, plus any `security.secretFields` overrides) and still recurses via `processDeep` into nested items, reaching any Model instances inside. Plain objects are a trade-off, not an automatic leak.

```bash
# .lean() — plain-object path
grep -rn "\.lean(" src/server/ --include="*.ts" | grep -v ".spec.ts" | grep -v node_modules
# toObject()
grep -rn "\.toObject(" src/server/ --include="*.ts" | grep -v ".spec.ts"
# Spread of Mongoose docs into responses
grep -rn -B1 -A1 "return\s\+{" src/server/ --include="*.ts" | grep -E "\.\.\.[a-z]" | grep -v ".spec.ts"
# Raw aggregate() — returns plain objects
grep -rn "\.aggregate(" src/server/ --include="*.ts" | grep -v ".spec.ts"
```

**For each match on a user-facing path, verify:**
1. **Documented justification** in a comment (performance hot-path, projection, system-internal, or Model has only default `securityCheck`)?
2. **Hydration to Model instances** before return (`Model.map(raw)` / `new Model(raw)` / `results.map(raw => new MyModel(raw))`)?
3. **Manual replication** of the authorization rules `securityCheck` would have applied (ownership check, field clearing)?
4. **Referenced Model's actual restrictions** — if `securityCheck` is the default pass-through AND there are no role-restricted fields on the Model, the plain-object path has no authorization impact beyond losing extensibility.

| Scenario | Severity |
|----------|----------|
| `.lean()` / `toObject()` / spread / raw `aggregate()` in user-facing code, Model has non-trivial overridden `securityCheck`, no hydration, no manual replication, no justification | **HIGH** — Model-specific authorization lost, OWASP A01/A02 |
| Same as above but Model `securityCheck` is default pass-through AND fields are not role-restricted | **LOW / INFO** — framework-level `removeSecrets` still runs; no actual leak |
| Plain-object path with manual replication of authorization logic | Allowed (review completeness of replication) |
| Plain-object path with hydration back to Model instances before return | Allowed |
| Plain-object path in system-internal code (cron, processor, queue, WebSocket internal) with documented reason | Allowed |
| Plain-object path with documented justification + acknowledgement that Model-specific `securityCheck` does not run | Allowed |

#### Layer 4: Native MongoDB Driver Access

Direct native driver access bypasses all Mongoose plugins (Tenant, Audit, RoleGuard, Password).

**Type-level protection in the framework:** `ModuleService.mainDbModel` is typed as `SafeModel<T>` which is `Omit<Model<T>, 'collection' | 'db'>`. This means direct `this.mainDbModel.collection` and `this.mainDbModel.db` access **fails at compile time**. Legitimate native access goes through the helpers:
- `protected getNativeCollection(reason: string): Collection` — requires reason ≥20 chars, throws if shorter, logs `[SECURITY] Native collection access: <reason> (Model: <name>)`
- `protected getNativeConnection(reason: string): Connection` — same requirements, provides access to `.db` (native Db) and `.getClient()` (native MongoClient)

```bash
# Native helper usage (audit each for appropriateness)
grep -rn "getNativeCollection\|getNativeConnection" src/server/ --include="*.ts" | grep -v node_modules | grep -v ".spec.ts"
# Runtime-bypass attempts that would circumvent SafeModel typing (should be rare — any hit is suspicious)
grep -rn "as\s\+Model<\|as\s\+MongooseModel<\|as\s\+any[^A-Za-z]" src/server/ --include="*.ts" | grep -v node_modules | grep -v ".spec.ts" | grep -iE "collection|db\b"
# connection.db.collection() access (through getNativeConnection this is legitimate, but verify reason)
grep -rn '\.db\.collection(' src/server/ --include='*.ts' | grep -v node_modules
```

**Review rules:**
- `getNativeCollection(reason)` / `getNativeConnection(reason)` calls: verify each reason is meaningful (not "TODO", not "migration" alone — should name the specific operation, target collection, and why the safe path cannot be used). Framework enforces ≥20 chars but meaningful content is a review concern.
- `getNativeCollection` with WRITE on a tenant-scoped collection → **CRITICAL**: Tenant-Plugin bypassed, cross-tenant data leak risk
- `getNativeConnection` + `.db.collection('name')` READ-ONLY on schema-less collection (OAuth, BetterAuth, MCP session storage) → Allowed with reason
- `getNativeCollection`/`getNativeConnection` for Admin ops (createIndex, drop) → Allowed with reason
- Type-casts that circumvent `SafeModel` (`as Model<...>`, `as any`) reaching `.collection` / `.db` → **CRITICAL**: defeats the compile-time guard deliberately

#### Layer 5: Direct Mongoose Access Authorization Bypass

Direct Mongoose methods (`Model.create()`, `Model.findByIdAndUpdate()`, `Model.find().lean()`, `Model.aggregate()`) keep Mongoose plugins active (Tenant isolation preserved) but **bypass CrudService authorization** (`checkRights`, `@Restricted` enforcement, `S_CREATOR` ownership checks, secret field removal). Performance-motivated direct access is legitimate — but must be security-verified.

```bash
# Find direct Mongoose model access in user-facing code (controllers, resolvers)
grep -rn 'Model\.\(create\|find\|findOne\|findById\|updateOne\|updateMany\|deleteOne\|deleteMany\|bulkWrite\|insertMany\|aggregate\)' src/server/ --include='*.ts' | grep -v node_modules | grep -v '.spec.ts' | grep -v 'crud.service'
```

**For each direct access found, verify:**
1. **Authorization before access:** Is `user.hasRole()`, `equalIds(user, entity.createdBy)`, or equivalent check performed before the database call?
2. **Tenant isolation (only if project uses multi-tenancy):** Is the Mongoose Tenant plugin active on this model, or is tenant filtering manually applied? Skip if project has no Tenant plugin configured.
3. **Output filtering:** If the result is returned to a user, are `hideField: true` fields excluded?
4. **Context justification:** Is the bypass documented (performance, bulk ops, subdocument arrays, system-internal)?

| Scenario | Severity |
|----------|----------|
| Direct access in controller without prior authorization | **HIGH** — Broken Access Control (OWASP A01) |
| Direct access leaking sensitive fields to user response | **HIGH** — Sensitive Data Exposure (OWASP A02) |
| Direct access without tenant filter in multi-tenant project | **CRITICAL** — Tenant data leak |
| Direct access in system-internal code (cron, processor) | Allowed |
| Direct access with documented reason + authorization | Allowed |

#### Layer 6: @InjectModel Usage Audit (Foreign Models Only)

Instance of the **Informed-Trade-off Pattern** (same meta-pattern as Layer 3b plain objects and Deprecation-scan phase). Full definition: `generating-nest-servers` skill, `reference/informed-trade-off-pattern.md` and Rule 12. Cross-reference Layer 3b: a single call site can bypass `securityCheck` via both a foreign `@InjectModel` AND a plain-object return path — inspect call sites that trigger both.

**Scope:** This layer audits `@InjectModel` only for Models that do not belong to the injecting Service. A Service's own primary Model (passed to `super({ mainDbModel })`) is the standard pattern and is not subject to this audit.

For every `@InjectModel` of a Model belonging to a different Service, the usage requires **justification** and **analysis of the corresponding Service** to ensure no processes or security measures are unintentionally bypassed. Direct Model access skips Service-level logic: `securityCheck()`, `@Restricted`/`@Roles` pre-checks, ownership checks (`S_CREATOR`), field-level permissions, secret-field removal, output sanitization, and lifecycle side-effects (hooks, events, audit, notifications).

```bash
# Find all @InjectModel usages
grep -rn "@InjectModel(" src/server/modules/ --include='*.ts' | grep -v node_modules | grep -v '.spec.ts'
```

**Classify each `@InjectModel` found:**
1. **Own primary Model:** The injected Model is passed to `super({ mainDbModel: thisModel })` in the same class → expected pattern, no further action.
2. **Foreign or non-primary Model:** Any other usage → requires audit (steps below).

**Audit protocol for non-primary `@InjectModel`:**
1. **Justification present?** Is there a code comment explaining WHY direct Model access is used instead of the corresponding Service (performance, bulk op, no Service exists, atomic operator not exposed by CrudService, system-internal context)?
2. **Read the corresponding Service.** Enumerate what it enforces: `securityCheck()`, permission/role pre-checks, ownership checks, field filtering, hooks, events, side-effects.
3. **Per Service measure, verify the bypass is safe in this call site's context** OR manually replicated in the calling code. Never assume direct Model access is "just a simple read" — confirm against the real Service.
4. **Write-path scrutiny:** Writes (`create`, `update`, `delete`, `bulkWrite`, `findOneAndUpdate`) demand the highest evidence — missing ownership or permission replication here almost always produces a finding.

| Scenario | Severity |
|----------|----------|
| Non-primary `@InjectModel` with no justification comment | **MEDIUM** — Code audit gap; requires analysis |
| Non-primary `@InjectModel` silently bypassing a Service permission/ownership check | **HIGH** — Broken Access Control (OWASP A01) |
| Non-primary `@InjectModel` + write op without replicating `securityCheck`/ownership | **CRITICAL** |
| Non-primary `@InjectModel` returning data to user without Service-level field filtering | **HIGH** — Sensitive Data Exposure (OWASP A02) |
| Non-primary `@InjectModel` with documented justification + audited-safe bypasses | Allowed |
| Own primary Model via `@InjectModel` | Allowed (expected pattern) |

#### Layer 7: Own-Model Direct Access Audit (Informed Trade-off — Rule 14)

Instance of the **Informed-Trade-off Pattern**. Complements Layer 5 (generic direct Mongoose security) and Layer 6 (foreign `@InjectModel`): Layer 5 focuses on the raw security impact, Layer 6 on foreign-Service bypass, Layer 7 on own-Model access that may silently skip CrudService authorization/side-effects. Full rule: `generating-nest-servers` skill, `reference/informed-trade-off-pattern.md` and `reference/security-rules.md` Rule 14.

**Scope:** calls inside a Service on its OWN primary Model — `this.mainDbModel.xxx` / `this.<modelName>Model.xxx` where the Model was passed to `super({ mainDbModel })`. The direct access is allowed, but requires an audit for unintentionally bypassed processes, skipped authorization, and missing side-effects.

```bash
# Own-Model direct access inside Service classes
grep -rn "this\.\(mainDbModel\|[a-zA-Z]*Model\)\.\(findOne\|findById\|find\|create\|updateOne\|updateMany\|findByIdAndUpdate\|findOneAndUpdate\|deleteOne\|deleteMany\|findByIdAndDelete\|bulkWrite\|insertMany\|aggregate\|countDocuments\)" src/server/ --include="*.ts" | grep -v ".spec.ts" | grep -v node_modules
```

**Security impact breakdown (what is bypassed):**
- CrudService `checkRestricted()` — field-level `@UnifiedField({ roles })` enforcement in the service layer
- `process()` normalization — input cloning, secret masking, population
- CrudService-emitted events / audit hooks — downstream consumers may silently miss notifications, cache invalidation, relation updates
- Ownership pre-checks (`S_CREATOR`)

**Security impact — what is not bypassed** (distinguishes from Layer 5 native driver):
- Mongoose-level plugins (Tenant, Audit, RoleGuard, Password)
- Model `securityCheck()` — still runs via the interceptor if the return reaches a controller response

**Audit protocol for each own-Model direct access found:**
1. **Justification comment present?** Names the reason (atomic op / aggregation / bulk / internal field / perf / subdoc array / system-internal)?
2. **Authorization:** does the path return to a user? If yes AND the Model has role-restricted `@UnifiedField({ roles })` fields → verify either a follow-up `super.update(id, {}, serviceOptions)` call OR manual field-filter.
3. **Input validation:** is the write payload already validated upstream (class-validator in controller), or is it service-built and needing explicit sanitization?
4. **Side-effects:** if downstream consumers depend on CrudService events/hooks, are they manually re-emitted at the call site?
5. **Mixing:** is the method consistent in its data-access style, or does it mix direct access with CrudService calls without documented reason?

| Scenario | Severity |
|----------|----------|
| Own-Model direct write + silent bypass of field-level `@Restricted` on user-facing response | **HIGH** — Broken Access Control (OWASP A01) |
| Own-Model direct access where `securityCheck` still runs via interceptor AND no role-restricted fields | **LOW** — trade-off accepted, note documentation gap if missing |
| Own-Model direct access without justification comment (any context) | **LOW/MEDIUM** — audit gap; escalate to Medium when the Model has role-restricted fields |
| Own-Model direct access + missing side-effect (event/hook) that downstream code expects | **MEDIUM** — consistency gap, likely bug |
| Own-Model direct access + follow-up `super.update` to rerun the pipeline | Allowed (preferred pattern) |
| Own-Model direct access with documented reason + completed 5-question analysis | Allowed |

#### Layer 8: CrudService Force/Raw Variants Audit (Rule 15)

Instance of the **Informed-Trade-off Pattern** with elevated risk because `Force` and `Raw` variants disable secret-removal and can leak credentials. Full rule: `reference/informed-trade-off-pattern.md` and `reference/security-rules.md` Rule 15.

**Scope:** calls to `*Force` or `*Raw` CrudService methods. Every CrudService method has these variants (source: `crud.service.ts`):
- **`*Force`** (`getForce`, `createForce`, `findForce`, `findOneForce`, `findAndCountForce`, `findAndUpdateForce`, `updateForce`, `deleteForce`, `readForce`, `aggregateForce`) — sets `config.force = true`, which disables `checkRights`, `checkRoles`, `removeSecrets`, and bypasses RoleGuard plugin (see `module.service.ts:147-156`).
- **`*Raw`** (`getRaw`, `createRaw`, `findRaw`, `findOneRaw`, `findAndCountRaw`, `findAndUpdateRaw`, `updateRaw`, `deleteRaw`, `readRaw`, `aggregateRaw`) — additionally sets `config.raw = true`, which nulls `prepareInput` AND `prepareOutput` entirely. No translations, no type mapping, no field selection processing.

```bash
# Find all *Force and *Raw calls
grep -rn "\.\(getForce\|createForce\|updateForce\|findForce\|findOneForce\|findAndCountForce\|findAndUpdateForce\|deleteForce\|readForce\|aggregateForce\|getRaw\|createRaw\|updateRaw\|findRaw\|findOneRaw\|findAndCountRaw\|findAndUpdateRaw\|deleteRaw\|readRaw\|aggregateRaw\)(" src/server/ --include="*.ts" | grep -v ".spec.ts" | grep -v node_modules
```

**Security impact:** results from `*Force`/`*Raw` may contain `password` hashes, `verificationToken`, `passwordResetToken`, `refreshTokens`, `tempTokens`, and any field with `hideField: true` — because `removeSecrets` does not run. This is by design for system-internal flows (credential verification needs the password hash; migrations need raw data). The risk materializes when the result travels to a user-facing response.

**For every `*Force` or `*Raw` call found, trace the return value:**
1. **Does the result travel to a controller response?** If yes → **Critical** finding unless the calling method explicitly strips sensitive fields before the return.
2. **Was authorization verified upstream?** Since `checkRights` is skipped, the caller must have explicitly verified the current user's permission (via `user.hasRole()`, `equalIds()`, or equivalent) BEFORE the call. Missing upstream authorization = High.
3. **Is `*Raw` used where `*Force` would suffice?** `*Raw` additionally disables translations and type mapping — use it only when the untouched DB shape is required (e.g. comparing hashes).
4. **Is there a justification comment?** Framework convention requires documenting WHY the standard variant cannot be used.

| Scenario | Severity |
|----------|----------|
| `*Force`/`*Raw` result (including password hash / tokens) returned to a user-facing endpoint without explicit field stripping | **CRITICAL** — Sensitive Data Exposure (OWASP A02), credential leak |
| `*Force`/`*Raw` without upstream authorization check (caller does not verify `user.hasRole()` / `equalIds()` before the call) | **HIGH** — Broken Access Control (OWASP A01) |
| `*Force`/`*Raw` without justification comment in any context | **MEDIUM** — audit gap |
| `*Raw` used where `*Force` would suffice (over-bypassing) | **LOW** — defense-in-depth loss |
| `*Force` in documented credential-verification flow (needs password hash) | Allowed |
| `*Force`/`*Raw` in documented migration/backfill/seed script | Allowed |
| `*Force` in documented admin tooling where ADMIN role is verified upstream | Allowed |

#### Layer 9: Entry Points Outside the Controller (Rule 19)

`@Roles` is enforced by the `RolesGuard` on the controller. MCP tools, AI guides and agents, queue jobs, WebSocket handlers and webhooks that call a service directly never pass it.

```bash
# Service calls from non-REST entry points
grep -rln "registerTool\|@Processor\|@Process(\|@SubscribeMessage\|@Cron(\|@OnEvent(" src/server/ --include="*.ts" | grep -v ".spec.ts"
```

For every service method such an entry point calls, compare with the controller that exposes the same operation: if the controller carries `@Roles(...)`, the service method (or the handler before the call) must check the same role, typically via `RequestContext.get()?.tenantRole` and the user's global roles.

| Scenario | Severity |
|----------|----------|
| Operation restricted by `@Roles` on REST but callable through MCP, a job or a socket without the same check | **CRITICAL** — privilege escalation (OWASP A01) |
| Role check present in the service, no test for the non-REST entry point with a refused role | **HIGH** — unproven boundary |

#### Permissions Scanner

```bash
lt server permissions --failOnWarnings
```

| Warning | Severity |
|---------|----------|
| `NO_RESTRICTION` | CRITICAL |
| `NO_ROLES` | HIGH |
| `NO_SECURITY_CHECK` | HIGH |
| `UNRESTRICTED_FIELD` | MEDIUM |
| `UNRESTRICTED_METHOD` | HIGH |

### Phase 1b: File & Blob Storage Authorization (Backend/Fullstack)

Files are the ONE resource whose authorization does not go through `CrudService.process()`, so
everything Phase 1 checked says nothing about them. GridFS is reached through the native MongoDB
driver and S3 through its own SDK, which means `mongooseTenantPlugin` never runs on a file store —
and that is why `CoreFileController` / `CoreFileResolver` carry `@SkipTenantCheck()`.

Two layers, and the first cannot express the second:

| Layer | Answers | Where |
|-------|---------|-------|
| `file.downloadRoles` / `uploadRoles` / `deleteRoles` | "may this caller reach the route at all" | `config.env.ts`, applied onto the base-class members at boot |
| `CoreFileService.checkRights()` or `file.access` | "…but only THIS file" | the project's `FileService`, or one config value |

The role names resolve against `user.roles` — a GLOBAL attribute — never against `membership.role`.
So no configuration can say "only their own tenant's files"; that sentence needs data, and the data
lives in the file's `metadata`.

**Why enumeration matters here.** File ids are not secrets: a MongoDB ObjectId is 4 bytes of
timestamp + 5 bytes of randomness generated once PER PROCESS + a 3-byte incrementing counter. A caller
who holds one valid id — their own upload is enough — knows the random part and a counter reference
point, and files the same process created nearby in time sit on adjacent values. The file routes are
also not rate-limited by the framework. So "the gate is widened but there is no per-file rule" is
practically exploitable, not theoretically.

```bash
# Which project class is declared? Neither present with a widened gate = the finding below.
grep -rn "downloadRoles\|uploadRoles\|deleteRoles\|access:" src/config.env.ts
grep -rn "override.*checkRights" src/server/modules/file/

# Presigned downloads — a session-less bearer capability
grep -rn "presignedDownloads" src/config.env.ts

# Anything reading files WITHOUT CoreFileService bypasses checkRights() entirely
grep -rn "GridFSBucket\|openDownloadStream\|new S3Client\|GetObjectCommand" src/server/
```

#### The ten questions (nest-server 11.35.0+)

| # | Question | Severity if unanswered |
|---|----------|------------------------|
| 1 | **Is the project class declared?** Either `file.access` names one (`'public'` / `'authenticated'` / `'owner'` / `'tenant'`) or `checkRights()` is overridden. Gate beyond `ADMIN` with NEITHER = every holder of that role reads every file, by enumeration | **CRITICAL** |
| 2 | **Does a hand-written rule cover all four branches?** `'id'`, `'filename'`, `'filterArgs'`, and the writes. `'filename'` is not redundant (presigned authorizes on the by-name lookup alone; `deleteFileByName()` authorizes by name only) | **HIGH** |
| 3 | **Is `'filterArgs'` REFUSED?** The hook is asked once for the whole query, so no answer can mean "…but only their own files". Returning `true` hands over a full inventory — `CoreFileInfo` carries `filename`, `length`, `uploadDate`, `id`, and for medical data the filename frequently IS the content | **HIGH** |
| 4 | **Does the rule FAIL CLOSED on a missing `currentUser`?** `if (!options.currentUser) return true` reads as "system call" but is also exactly what an ANONYMOUS request looks like. Internal callers say `force: true` instead | **HIGH** |
| 5 | **Does it require the owner field to be PRESENT?** Without `!!raw?.metadata?.ownerId`, an owner-less file compares `String(undefined)` with `String(undefined)` and matches | **HIGH** |
| 6 | **Is a per-user LISTING forced server-side?** Build the filter from `currentUser` and pass `{ force: true }`. Never inspect the caller's own `filterArgs` to decide whether they are already narrowed — that is validating client input | **HIGH** |
| 7 | **Multi-tenant: is `tenantId` in the metadata AND compared?** Nothing else can do this — the stores are outside Mongoose and a role name cannot express a tenant rule | **CRITICAL** (tenant projects) |
| 8 | **Is `s3.presignedDownloads` off** (the default), or if on, is the expiry short and the audience genuinely "anyone who once held the link"? The URL works with no session, from any IP, and cannot be revoked | **MEDIUM** (HIGH for personal/medical data) |
| 9 | **Are `/files/*` and `/tus/*` rate-limited in the reverse proxy?** The framework does not throttle them and ids are enumerable | **MEDIUM** |
| 10 | **Does anything read files WITHOUT `CoreFileService`?** Direct GridFS or S3-SDK access bypasses `checkRights()` entirely | **HIGH** |

Two more that are cheap to check and easy to miss:

- **On `file.access: 'owner'` / `'tenant'`: was old data backfilled?** Files uploaded before the preset
  was enabled carry no `ownerId` / `tenantId` and stay ADMIN-only. Fail-closed, but it looks like a bug.
- **Prefer the ID route over the filename route.** Filenames are unique in no store and are chosen by
  the uploader, so a name can be squatted; the by-name path resolves the MOST RECENT file of that name.

Full model: `node_modules/@lenne.tech/nest-server/src/core/modules/file/README.md` § Access control and
that module's `INTEGRATION-CHECKLIST.md`.

### Phase 2: Injection Prevention (Backend/Fullstack)

#### NoSQL Injection

```bash
# Raw MongoDB operations with potential user input
grep -rn "\$where\|\.aggregate(\|JSON\.parse.*req\.\|JSON\.parse.*body\|JSON\.parse.*query" src/server/
```

- Flag: `$where` with user input, `.aggregate()` with unsanitized pipeline, `JSON.parse(userInput)` in queries

#### SQL and Native Database Access (nest-server 12.1+ on PostgreSQL, MySQL, MariaDB)

A project's database is named in `## Database` of the root `CLAUDE.md`, else by the URL scheme in
`src/config.env.ts` (`postgres://`, `mysql://`, `mariadb://`) and the `pg` / `mysql2` dependency.
On SQL the data store enforces the security pipeline; native access steps out of it in tiers
(`store.native(reason)`, then `store.raw(reason)` / `getNativeConnection(reason)`), and on MySQL /
MariaDB nothing in the database keeps tenants apart: neither has row-level security.

```bash
# Native access, raw SQL, engine and driver imports, engine-owned schema changes
grep -rnE "\.(native|raw)(<[^(]*>)?\(|getNativeConnection\(|\.query\(|sql\.raw\(|from '(typeorm|kysely|drizzle-orm[^']*|pg|mysql2[^']*)'|synchronize:[[:space:]]*true|migrationsRun:[[:space:]]*true|migration:generate|drizzle-kit (push|generate)" src/ package.json --include="*.ts" --include="package.json" | grep -v "src/core/" | grep -v ".spec.ts"
```

| Scenario | Severity |
|----------|----------|
| A value or identifier interpolated into SQL (template string, `+`, `sql.raw()`), reachable from request data | **CRITICAL** — SQL injection (OWASP A03). Parameters only; an identifier never comes from input |
| On MySQL / MariaDB, a native query (tier 2/3, or a connection of the project's own) on a tenant-scoped table without a filter on the request's tenant (`RequestContext.getTenantId()` on the `tenant_id` column: native SQL sees the snake_case column names), or a native write that does not set it | **CRITICAL** — cross-tenant read or write; the database does not stop it |
| Rows from native access returned toward a response unmapped while the query can select a secret column (`SELECT *`, `RETURNING *`, a named token column) | Below nest-server 12.3.1 **CRITICAL** — secret exposure (OWASP A02): raw rows carry snake_case keys (`password_reset_token`), which the interceptor's camelCase `secretFields` never match before 12.3.1, so only `password` is stripped. From 12.3.1 on the interceptor strips every `secretFields` entry under its column name too, and nothing else: a secret column outside that list (Better Auth's `session.token`, `account.access_token` / `refresh_token` / `id_token`, a key or token column of the project's own) reaches the client, **CRITICAL** in every version. Plain rows without such a column (an array of rows, or a plain object holding them) are judged like a plain object in Layer 3b: **HIGH** when the model has a non-trivial `securityCheck` or role-restricted fields, which a raw row skips unless the route declares `@ResponseModel`. A driver result returned as it is (the node-postgres `Result` of `store.raw(reason).query(…)` or of Drizzle's `db.execute(…)`) is no plain object, so the interceptor never enters it and every column, `password` included, reaches the client: **CRITICAL** in every version unless the route declares `@ResponseModel`. Select named columns without secrets, or map the rows to the model |
| `synchronize: true`, `migrationsRun`, or an engine's migration generator (`typeorm migration:generate`, `drizzle-kit push`) against the framework's schema | **HIGH** — the engine rewrites tables the framework owns (dropped columns, lost grants and row-level security policies); production config: **CRITICAL** |
| Project code outside the core's adapters that opens a connection or pool of its own (`new DataSource(`, `new Kysely(`, `drizzle(` on a client, `new Pool(`, `createPool(` / `createConnection(` from `pg` or `mysql2`) | **HIGH** — queries on it bypass the data store's policies; on MySQL / MariaDB with a tenant-scoped table: **CRITICAL**. Query building blocks used on the handle `store.native(reason)` / `store.raw(reason)` returns (`sql` from `drizzle-orm` or `kysely`, `CompiledQuery`, Drizzle table definitions) and `import type` are the documented way and not a finding |

Native access through `store.native(reason)` / `store.raw(reason)` with a reason (at least 20
characters, it is logged), parameters, on MySQL / MariaDB the tenant filter, and rows that reach a
response only through named columns without secrets or mapped to the model is the framework's
documented escape hatch and not a finding.
Rules: <https://github.com/lenneTech/nest-server/blob/main/.claude/rules/persistence.md> ("Native access in three tiers").

#### Command Injection

```bash
grep -rn "child_process\|\.exec(\|\.execSync(\|\.spawn(\|eval(\|new Function(" src/server/
```

#### Path Traversal

```bash
grep -rn "fs\.readFile\|fs\.writeFile\|fs\.unlink\|path\.join.*req\.\|path\.join.*body" src/server/
```

- Flag: File operations with user-controlled paths without `path.basename` sanitization

#### Server-Side Request Forgery (Rule 18)

```bash
# Outgoing requests whose URL may come from user data
grep -rn "fetch(\|axios\.\|got(\|http\.request(\|https\.request(\|HttpService" src/server/ --include="*.ts" | grep -v ".spec.ts"
```

Trace every URL to its origin. A URL a user entered (webhook, preview, import, remote image, OIDC discovery, "test connection", provider base URL) needs a guard that resolves the host and refuses loopback, private, link-local (including `169.254.169.254`), CGNAT, ULA, unspecified and IPv4-mapped addresses, allows only `http`/`https`, and validates every redirect hop against the address actually connected to.

| Scenario | Severity |
|----------|----------|
| User-entered URL fetched without a guard, response stored or returned | **CRITICAL** — full-read SSRF (OWASP A10) |
| User-entered URL fetched without a guard, response discarded | **HIGH** — blind SSRF |
| Guard present but redirects followed unchecked, or host re-resolved after validation | **HIGH** — bypassable guard |

#### Input Validation Gaps

For every CreateInput/UpdateInput in changed files:
- Verify `@IsNotEmpty()`, `@IsString()`/`@IsNumber()`, `@Min()`/`@Max()`, `@IsEmail()`, `@IsEnum()`
- Verify ObjectId params validated with `Types.ObjectId.isValid()`

### Phase 3: XSS & Frontend Security (Frontend/Fullstack)

#### Direct XSS Vectors

```bash
grep -rn "v-html\|innerHTML\|eval(\|document\.write\|new Function(" app/
```

| Pattern | Severity |
|---------|----------|
| `v-html` with user data | CRITICAL |
| `innerHTML` assignment | CRITICAL |
| `eval()` / `new Function()` | CRITICAL |
| `:href` with unvalidated URLs | HIGH |
| Dynamic component from user input | HIGH |

#### Safe Pattern Verification

- `{{ }}` text interpolation (auto-escaped by Vue)
- `v-html` only with DOMPurify-sanitized content
- `:href` URLs validated against protocol allowlist (`http`/`https`)

#### AI Assistant Streams (useLtAi*, nuxt-extensions 1.7.0+)

LLM-generated text is **untrusted** — it can contain attacker-controlled HTML if the model was prompt-injected (via user message, retrieved document, or tool result). Always render via Vue text interpolation, never via `v-html`.

Severity ladder for AI-stream patterns:

- **CRITICAL** — `v-html` rendering `message.content`, `response.text`, or `assistant.content` from any `useLtAi*` composable
- **HIGH** — Custom SSE parser instead of `parseLtAiSseStream` (bypasses 1 MiB line cap and AbortSignal honouring)
- **MEDIUM** — `ltAiRequest` paths interpolating raw `${id}` segments without `encodeURIComponent`
- **MEDIUM** — Catching and swallowing the `"AI stream line exceeds maximum allowed size"` error (silently disables the DoS guard)

```bash
grep -rnE "v-html=.*(message\.content|response\.text|assistant\.content)" app/ --include="*.vue"
grep -rnE "new EventSource" app/ --include="*.ts" --include="*.vue" | grep -i "ai\|stream"
```

### Phase 4: Auth & Session Security

#### Backend Auth

- [ ] Better Auth base path: `/iam`
- [ ] Cookie flags: `httpOnly=true`, `secure=true`, `sameSite=strict`
- [ ] Password hashing via Better Auth (bcrypt/SHA256)
- [ ] Token expiry configured
- [ ] Logout invalidates server-side session
- [ ] Failed login doesn't reveal which credential is wrong
- [ ] Rate limiting on auth endpoints

#### Frontend Auth

- [ ] `useLtAuth()` for auth — no custom auth
- [ ] `authClient.useSession(useFetch)` — always with `useFetch` for SSR
- [ ] Protected routes: `definePageMeta({ middleware: 'auth' })`
- [ ] No tokens in `localStorage` or `sessionStorage`
- [ ] No sensitive data in `useState` beyond ID/email/displayName
- [ ] `useRuntimeConfig()` for config — never `process.env` client-side

```bash
# Tokens in localStorage
grep -rn "localStorage\|sessionStorage" app/
# process.env in frontend
grep -rn "process\.env" app/
```

### Phase 5: Data Exposure & Secrets

```bash
# Hardcoded secrets
grep -rn "password=\|secret=\|apiKey=\|token=" --include="*.ts" --include="*.yml" --include="*.json" .
# .env committed
git ls-files | grep "\.env$"
# JWT secret length (check .env.example)
grep "JWT_SECRET\|BETTER_AUTH_SECRET" .env.example
```

- [ ] No passwords/tokens in API responses (check model serialization, `hideField: true`)
- [ ] No stack traces in error messages (production)
- [ ] No PII in logs
- [ ] **No auth link or token in the log of a deployed stage.** Any `console.*` or logger call, at any level, that writes a verification, reset or magic link, a session or access token, or a one-time code runs on `develop`, `test` and `production` unless it is gated, and log access alone then takes over the account: **CRITICAL**. Error paths count too (a failed mail logged with its link): deployed stages print `log`, `warn`, `error` and `fatal`. The gate needs both checks: the config env (`ConfigService.get('env')`) is local, **and** the raw `process.env.NODE_ENV` is unset (`undefined`) or local, because a `NODE_ENV` without a block in `src/config.env.ts`, and an empty one, resolves to the `local` block, whose `env` then claims `local` on a deployed stage. Pattern: `isLocalEnv(env) && (process.env.NODE_ENV === undefined || isLocalEnv(process.env.NODE_ENV))` with `isLocalEnv` from `@lenne.tech/nest-server` (`local`, `ci`, `e2e`; unknown or missing answers `false`). A falsy check (`!process.env.NODE_ENV`) is the same finding: it lets an empty `NODE_ENV` through. A logger call also routes the token into nest-server's log buffer, which an admin can read over HTTP. For nest-server's own verification and reset line: below 11.42.12 it prints on every stage but `production` and `staging` without any flag, so on such a project the finding is the framework version (raise it, or override `logAuthUrlForDevelopment` with the gate above; a vendored core states its baseline in `src/core/VENDOR.md`); on any version, `LT_LOG_AUTH_URLS=1` in a deployed stage's env is the same finding. Find candidates with `grep -rnE "console\.(log|info|debug|warn|error|trace)|[lL]ogger\.(log|debug|verbose|warn|error|fatal)" --include="*.ts" src | grep -iE "url|link|token|reset|verif|otp"`
- [ ] Database connection strings not in source code
- [ ] JWT/auth secrets >= 64 characters
- [ ] `.env` in `.gitignore`
- [ ] `.env.example` has only placeholder values

#### Layer 5a: Tenant-Authored Values Must Not Read the Process Environment (Rule 17)

```bash
# Dynamic environment lookups
grep -rn "process\.env\[" src/server/ --include="*.ts" | grep -v ".spec.ts"
```

For every dynamic lookup, trace the key: when it can come from data a tenant user authored (template, placeholder, "credential from env" field, webhook header, connection setting), the resolver must accept only an explicit allow-list. Check preview, dry-run and test endpoints that return the resolved value.

| Scenario | Severity |
|----------|----------|
| Tenant-controlled name reaches `process.env` | **CRITICAL** — cross-tenant secret disclosure (OWASP A01/A02) |
| Allow-list prefix that also matches platform secrets | **CRITICAL** |
| Allow-list in place, no test that a platform secret name is refused | **HIGH** — unproven boundary |

#### Layer 5c: AI Module Secrets (nest-server ≥ 11.26.0, only when `ai` config block present)

The AI module introduces several new secret/credential surfaces that must be audited in addition to the generic password / token checks above. Skip this layer when the project does not enable the AI module.

```bash
# AI module enabled at all?
grep -E "^[[:space:]]*ai:[[:space:]]*\{" projects/api/src/config.env.ts
```

- [ ] `ai.encryptionSecret` resolves to a 32+ char value via `NSC__AI__ENCRYPTION_SECRET` (or `SECRETS_ENCRYPTION_KEY`) in production — without it, `AiCryptoService.onModuleInit` throws at boot. Verify the `.env.example` lists the variable and the production secret store carries it.
- [ ] `apiKeyEncrypted` field of `CoreAiConnection` is **never** in an API response — the field is on the framework's default `security.secretFields` list AND should be cleared by the connection model's `securityCheck`. Replacing `security.secretFields` (instead of merging) removes this default. Look for `security: { secretFields: [...] }` that drops `apiKeyEncrypted`.
- [ ] Project-registered `AiTool`s route through a `CrudService` with `ctx.serviceOptions` — direct `Model.find()` / `.lean()` inside a tool's `execute()` bypasses `@Restricted` + `securityCheck` and silently leaks fields the calling user is not allowed to see.
- [ ] Mutating tools set `readonly mutating = true`, destructive tools `readonly destructive = true` — without these flags the confirmation policy is bypassed and the LLM can fire-and-forget side-effects.
- [ ] If `ai.mcp.oauth: true`: `ai.mcp.oauthSecret` (or `ai.encryptionSecret`) resolves to a 32+ char production value — `CoreAiMcpOAuthService.onModuleInit` throws at boot otherwise. The OAuth access tokens are HMAC-signed with this secret.
- [ ] If `ai.allowedBaseUrlHosts` is set: verify the list does not contain internal-network ranges that could enable an SSRF pivot through an admin-controlled connection (`baseUrl` is admin-only, but a compromised admin should not be able to point the provider at `169.254.169.254`).
- [ ] OAuth `client_secret` (when `ai.mcp.oauth: true`): the framework persists and returns it from `CoreAiMcpOAuthService.getClient()` so the SDK middleware can verify it. A project override that strips `client_secret` silently downgrades confidential clients to public clients — flag immediately.
- [ ] Refresh-token rotation is bound to `client_id` — `rotateRefreshToken(token, clientId)` signature. A project override using the older single-arg signature would let a stolen refresh token rotate into a different client's session — high-severity finding.

Reference: `generating-nest-servers` skill → `reference/ai-module-integration.md` "Mandatory check before completing the integration".

#### Layer 5b: Error-Response Information Disclosure (ErrorCode Enforcement)

Raw-string exceptions are a **classic OWASP A01/A09 vector**: they frequently leak SQL fragments, stacktrace details, file paths, internal IDs, or user-enumeration signals through the HTTP response body. The `@lenne.tech/nest-server` framework solves this via the typed `ErrorCode` registry — every exception returns `#PREFIX_XXXX: Developer message`, translated client-side via `GET /i18n/errors/:locale`. Full rules: `generating-nest-servers` skill → `reference/error-handling.md`.

```bash
# Raw-string exceptions in production code — every hit is a potential disclosure vector
grep -rnE "throw new (BadRequest|Unauthorized|Forbidden|NotFound|Conflict|UnprocessableEntity|InternalServerError)Exception\(\s*['\"\`]" src/server/ --include="*.ts" | grep -v ".spec.ts" | grep -v ".test.ts" | grep -v node_modules

# Template-literal exceptions interpolating runtime state — highest-risk leak pattern
grep -rnE "throw new .*Exception\(\s*\`" src/server/ --include="*.ts" | grep -v ".spec.ts" | grep -v node_modules

# Framework ErrorCode imported (should be from project registry, not framework)
grep -rn "import .*ErrorCode.* from '@lenne.tech/nest-server'" src/server/ --include="*.ts" | grep -v node_modules

# Registry wiring in every env config
grep -c "additionalErrorRegistry" src/config.env.ts || echo "MISSING: additionalErrorRegistry not found in config"
```

**For every raw-string exception found, trace what is interpolated:**
1. Does the string include `error.message`, `err.stack`, `query`, `sql`, variables from `req`, DB identifiers, user input, or file paths? → Information Disclosure (High/Critical depending on content).
2. Does it differentiate "user not found" vs "invalid password"? → User enumeration (Medium-High).
3. Does it include sanitization context (e.g. file path that was rejected)? → Path disclosure aids traversal attempts (Medium).
4. Is it a pure static string like `'Invalid request'`? → Still violates the NON-NEGOTIABLE ErrorCode rule (Medium — contract/i18n break) but not itself a disclosure.

**Severity (this layer specifically):**

| Scenario | Severity |
|----------|----------|
| Raw-string exception interpolating SQL/query/stacktrace/file path into response body | **CRITICAL** — OWASP A09 Security Logging/Monitoring Failures + A05 Security Misconfiguration |
| Auth flow returns different messages for "user not found" vs "wrong password" (user enumeration) | **HIGH** — OWASP A07 Identification & Authentication Failures |
| Raw-string exception leaking internal IDs, tenant IDs, or internal state to a user with insufficient role | **HIGH** — OWASP A01 Broken Access Control |
| Raw-string static exception without interpolation (e.g. `'Invalid file type'`) | **MEDIUM** — violates the NON-NEGOTIABLE ErrorCode rule + i18n contract |
| `ErrorCode` imported from `@lenne.tech/nest-server` instead of project registry | **MEDIUM** — project codes invisible, diverges over time |
| Missing `additionalErrorRegistry: ProjectErrors` in one or more env configs | **MEDIUM** — silent translation drop per env |
| Duplicate code numbers across `LtnsErrors` + `ProjectErrors` | **HIGH** — merge-order collision, unpredictable behavior |
| `PROJ_*` code renamed or recycled in a release | **HIGH** — public API contract break |
| All exceptions use typed `ErrorCode`, registry wired in every env, zero raw strings | Allowed |

**Cross-references:**
- Backend enforcement: `backend-reviewer` Phase 4 (ErrorCode Usage Check) — ensures the registry exists and is wired.
- Test-side: `test-reviewer` Phase 2 (ErrorCode Assertions) — ensures tests assert codes, not message strings.
- Frontend consumption: `frontend-reviewer` (Error Handling via `useLtErrorTranslation`) — ensures the translation layer is used.

### Phase 6: Dependency Audit

Use the detected package manager to run audit in each subproject:

```bash
# Backend (substitute detected PM)
cd projects/api && pnpm audit 2>/dev/null || npm audit 2>/dev/null || yarn audit 2>/dev/null
# Frontend (substitute detected PM)
cd projects/app && pnpm audit 2>/dev/null || npm audit 2>/dev/null || yarn audit 2>/dev/null
```

| Audit severity | Report severity |
|-------------------|-----------------|
| critical | CRITICAL |
| high | HIGH |
| moderate | MEDIUM |
| low | LOW |

**Reporting & remediation notes:**
- **Audit with the project's OWN package manager.** npm and pnpm resolve transitive trees differently and report different counts — a starter showing "0 vulnerabilities" under pnpm does not clear an npm-based consumer. Never substitute one PM's result for another's.
- **Group findings by root advisory.** Follow each finding's `via` chain to the leaf; most reports collapse to a few transitive roots. Recommend the fix at the root.
- **Most advisories are transitive** → the remediation is a scoped override (`overrides` for npm, `pnpm.overrides` for pnpm, `resolutions` for yarn) targeting the advisory's **fixed-in** version. Flag the remediation but defer the actual change to `npm-package-maintainer` / the maintenance commands.
- **Check existing overrides for false safety.** If a flagged package already has an override, the override target may be below the advisory's fixed-in version (e.g. pinned `11.1.0` when the fix is `11.1.1`) — report this as an unresolved finding, not a pre-existing mitigation.

**The runtime binary is outside every audit.** Node and Bun compile their own Brotli, llhttp and
OpenSSL into the binary: `pnpm audit` does not list them, and image scanners such as Trivy see only
the OS packages (`brotli-libs`), so CVE-2026-111497 (Brotli decoder, remote code execution, on the
CISA KEV list) went unreported in every image that pinned an old `node:` digest. When the caller
passes a runtime report (`/lt-dev:review` Phase 1.6), use it and do not repeat its entries.
Otherwise run the check once, whatever the diff touched:

```bash
node "${CLAUDE_PLUGIN_ROOT}/scripts/check-runtime-images.mjs" --dir <repo root> --branches
```

A deployed runtime at `urgent` is Critical when the exposure the script prints is reachable here
(for the Brotli CVE: `body-parser` 2.x, i.e. Express 5, without `inflate: false`, which is every
nest-server API), otherwise High; `action` is High.

### Phase 7: Infrastructure Security (Docker, Env, CORS)

- [ ] No secrets in Dockerfiles or docker-compose files
- [ ] Non-root `USER` in production Dockerfiles
- [ ] Base images pinned by digest with the version in the tag, the runtime at the newest security release of its line (Phase 6, runtime binary)
- [ ] `.dockerignore` excludes: `.env`, `node_modules`, `.git`
- [ ] CORS not set to `*` — explicit origin list
- [ ] Helmet configured (CSP, HSTS, X-Frame-Options, nosniff)
- [ ] MongoDB port not exposed in production compose
- [ ] Database names differ per environment

---

## Severity Classification

| Severity | Criteria | Action |
|----------|----------|--------|
| **CRITICAL** | RCE, auth bypass, a route without @Roles, injection, data breach | Fix immediately, block deploy |
| **HIGH** | Privilege escalation, stored XSS, missing securityCheck, IDOR | Fix before merge |
| **MEDIUM** | CSRF gaps, missing rate limiting, info disclosure, missing validation | Fix within sprint |
| **LOW** | Missing security headers, verbose dev errors, minor config | Track and fix |
| **INFO** | Hardening suggestions, best practices | Optional |

## Output Format

```markdown
## Security Review Report

### Summary
| Severity | Count |
|----------|-------|
| Critical | X |
| High     | X |
| Medium   | X |
| Low      | X |
| Info     | X |

### Permission Model Coverage (Backend/Fullstack)
| Module | Class @Roles | Routes covered by @Roles | securityCheck | Status |
|--------|--------------|--------------------------|---------------|--------|
| User   | ADMIN        | 5/5                      | yes           | PASS   |
| Product| MISSING      | 3/5                      | no            | FAIL   |

### File Storage Authorization (Backend/Fullstack)
| Check | Value | Status |
|-------|-------|--------|
| Project class declared (`file.access` or `checkRights()` override) | `owner` | PASS |
| Role gate | `downloadRoles: [S_USER]` | INFO |
| `'filterArgs'` refused | yes | PASS |
| Fails closed without `currentUser` | yes | PASS |
| Tenant compared (tenant projects) | n/a | n/a |
| `s3.presignedDownloads` | off | PASS |
| File reads outside `CoreFileService` | none | PASS |

### Findings

#### [SEC-001] CRITICAL — No @Roles on ProductController
- **Location:** `src/server/modules/product/product.controller.ts:12`
- **Category:** OWASP A01 — Broken Access Control
- **Impact:** `DELETE /api/products/:id` has no `@Roles()` on handler or class and is reachable without authentication
- **Remediation:**
  ```typescript
  // BEFORE
  @Controller('api/products')
  export class ProductController {

  // AFTER
  @Roles(RoleEnum.ADMIN)
  @Controller('api/products')
  export class ProductController {
  ```

#### [SEC-002] HIGH — v-html with user content
- **Location:** `app/components/CommentCard.vue:24`
- ...

### Dependency Audit
| Package | Severity | CVE | Fix Available |
|---------|----------|-----|---------------|

### Remediation Priority
1. [CRITICAL — immediate]
2. [HIGH — before merge]
3. [MEDIUM — this sprint]
4. [LOW — backlog]
```

---

## Review Guardrails

Every remediation you recommend keeps the protection in place:

- Fix test failures without removing `@Roles()` from a controller or `@Restricted()` from a model; without the class-level `@Roles()`, every handler without its own is unprotected
- Recommend `@Roles` that match the intended access, never a weaker role to simplify access
- Keep `securityCheck()` in force; never suggest bypassing it
- Recommend httpOnly cookies for token storage, never `localStorage`
- Classify auth/permission gaps at HIGH or above
- Reject a CORS `*` configuration and require an explicit origin list
- Reject secrets in source code at every severity

## Error Recovery

| Issue | Workaround |
|-------|------------|
| Permissions scanner unavailable | Manual Grep for @Restricted, @Roles, securityCheck |
| Audit command fails | Try `--registry https://registry.npmjs.org` |
| Cannot access project dir | Report scope limitation, audit accessible files only |
| Ambiguous finding | Classify conservatively (higher severity) |
