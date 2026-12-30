---
name: generating-nest-servers
description: 'Handles all NestJS and @lenne.tech/nest-server work: modules, services, controllers/resolvers, models, DTOs, @Roles/@Restricted security, `lt server` generators, API tests via TestHelper, and debugging. Activates on files under src/server/, REST/GraphQL endpoints, and on "Backend bauen", "Endpoint anlegen", "Modul erstellen". NOT for Vue/Nuxt frontend (use developing-lt-frontend). NOT for nest-server version updates (use nest-server-updating). NOT for TDD orchestration (use building-stories-with-tdd).'
paths:
  - "**/src/server/**"
  - "**/projects/api/**"
  - "**/packages/api/**"
  - "**/*.module.ts"
  - "**/*.service.ts"
  - "**/*.controller.ts"
  - "**/*.resolver.ts"
  - "**/*.model.ts"
---

# NestJS Server Development Expert

## Gotchas

- **`declare` keyword on Model properties kills decorators** — `declare name: string` tells TypeScript "this property exists but isn't emitted at runtime" — which means Mongoose/Typegoose decorators (`@Prop`, `@Field`) attached to it are lost. Always use `name!: string` (definite assignment) or `name: string = ''` (default value) on model fields. Tests pass silently in memory but production MongoDB writes drop the field.
- **`securityCheck()` returning `this` unchanged is a red flag** — A trivial `return this;` implementation means no permission boundary exists on the model. The decorator system requires `@Restricted`/`@Roles` + an actual check (usually filtering sensitive fields or verifying ownership). If the model genuinely has nothing to restrict, add a comment explaining why — otherwise it will be flagged in every security review.
- **Code that extends the framework follows four NestJS 12 rules** — (1) A Core service override that declares its own constructor marks each optional parameter `@Optional()` itself: NestJS 12 reads the flags from the class whose constructor runs, so an unmarked `mapper?: X` becomes required, and where nothing provides it the boot fails with `Nest can't resolve dependencies of the XService (…, ?)`. A subclass without a constructor of its own keeps the parent's flags. (2) Import `@nestjs/*` symbols and types from the package root (`import type { JwtSignOptions } from '@nestjs/jwt'`), never from `…/dist/…`: `@nestjs/{jwt,mongoose,passport,schedule,swagger,terminus}` export only their root, so a deep path fails with `TS2307` or `ERR_PACKAGE_PATH_NOT_EXPORTED`. A type the root does not export is derived from one it does (`NonNullable<ApiPropertyOptions['enum']>`). (3) A GraphQL upload argument uses `import { GraphQLUpload } from '@lenne.tech/nest-server'`, never `graphql-upload/GraphQLUpload.js`: the scalar accepts only `Upload` instances of its own copy, the multipart middleware is nest-server's, and with two copies every upload fails with `Upload value invalid.`. (4) No relative dynamic `import()` in source: no specifier works everywhere (`tsc` output needs `./x.js`, a ts-node source run does not map it to `.ts`); use a static import, or move what a cycle needs into a module of its own.
- **An ESM project (`"type": "module"` in the API's `package.json`) needs five more rules, and its tests do not enforce the worst one** — nest-server is an ES module from 12.0 on; a CommonJS project keeps writing code as before. In an ESM project: (1) every relative import names the emitted file, `./x.js` or `./dir/index.js` (current `lt server` generators write it there); (2) a JSON import carries `with { type: 'json' }`, and `__dirname` becomes `import.meta.dirname`; (3) an interface or type alias in a decorated signature is imported with `import type` (`TS1272` otherwise), never a class whose type drives dependency injection; (4) a CommonJS package whose names Node's analysis misses takes a type-only or default import: `import { Connection } from 'mongoose'` passes every vitest test and fails the production start with `does not provide an export named 'Connection'`, so start the built server (`check:server-start`) after such an import; (5) a decorated property or constructor parameter typed by a class from an import cycle (two models referencing each other) is typed `WrapperType<X>` (nest-server export), otherwise the start throws `Cannot access 'X' before initialization`. Converting a project is its own step (`lt server convert-esm`), never a side effect of a feature (`nest-server-updating`).
- **`--controller` flag generates REST — even in GraphQL projects** — `lt server object <name> --controller` produces a REST controller by default. For GraphQL projects, use `--resolver` instead. The CLI does not auto-detect from the project's existing pattern.
- **`CrudService` is the default — always extend it** — New modules often get hand-rolled service classes instead of `extends CrudService`. The framework's pagination, filtering, population, and permission integration all depend on CrudService inheritance. Hand-rolled services break `/api/<entity>/find` queries silently for consumers.
- **The database is decided once and recorded, not assumed** — from nest-server 12.1 on a project runs on MongoDB, PostgreSQL, MySQL / MariaDB or several of them. A new project, or a new module with data of its own, gets its database by the procedure in [reference/choosing-a-database.md](${CLAUDE_SKILL_DIR}/reference/choosing-a-database.md), recorded as `## Database` in the root `CLAUDE.md`; an existing project keeps its database. On a model routed to SQL, `this.mainDbModel.find(…)` is refused: use the `CrudService` or `this.dataStore`.
- **Module models extend the project's `PersistenceModel`, objects extend `CoreModel`** — `lt server module` generates `export class X extends PersistenceModel` with `import { PersistenceModel } from '../../common/models/persistence.model'` (the project base, itself `extends CorePersistenceModel`), which carries id, timestamps and createdBy/updatedBy. `lt server object` generates `extends CoreModel` for embedded, non-persisted types. A module model on `CoreModel` loses those persistence fields.
- **Alphabetical property order is enforced in reviews** — Class fields, DTO properties, and model definitions are reviewed for alphabetical ordering. Generated code from `lt server` usually respects this; hand-edited additions often break it. Run a final pass before committing.

## Ecosystem Context

Developers typically work in a **Lerna fullstack monorepo** created via `lt fullstack init`:

```
project/
├── projects/
│   ├── api/    ← nest-server-starter (depends on @lenne.tech/nest-server)
│   └── app/    ← nuxt-base-starter (depends on @lenne.tech/nuxt-extensions)
├── lerna.json
└── package.json (workspaces: ["projects/*"])
```

**Package relationships:**
- **nest-server-starter** (template) → depends on **@lenne.tech/nest-server** (core package)
- **nuxt-base-starter** (template) → depends on **@lenne.tech/nuxt-extensions** → aligned with nest-server
- This skill covers `projects/api/` and any code depending on `@lenne.tech/nest-server`

## When to Use This Skill

- Creating/modifying NestJS modules, services, controllers, resolvers, models
- Running/debugging the NestJS server (`pnpm start`, `pnpm run dev`, `pnpm test`)
- Using `lt server module`, `lt server object`, `lt server addProp`, `lt server create`
- Creating API tests for controllers/resolvers
- Analyzing existing NestJS code, architecture, relationships
- Answering NestJS/@lenne.tech/nest-server questions

**Rule: If it involves NestJS or @lenne.tech/nest-server in ANY way, use this skill!**

## Skill Boundaries

| User Intent | Correct Skill |
|------------|---------------|
| "Create a NestJS module" | **THIS SKILL** |
| "Debug a service error" | **THIS SKILL** |
| "Add a REST endpoint" | **THIS SKILL** |
| "Add an AI tool / chat endpoint / MCP server" (nest-server ≥ 11.26.0) | **THIS SKILL** — see `reference/ai-module-integration.md` + `reference/mcp-integration.md` |
| "Update nest-server to v14" | nest-server-updating |
| "Write tests first, then implement" | building-stories-with-tdd |
| "Update npm packages" | maintaining-npm-packages |
| "Build a Vue component" | developing-lt-frontend |
| "Run lt fullstack init" | using-lt-cli |

## Related Skills & Commands

- `developing-lt-frontend` - For ALL Nuxt/Vue frontend development (projects/app/)
- `building-stories-with-tdd` - For TDD workflow (tests first, then implementation)
- `using-lt-cli` - For Git operations and Fullstack initialization
- `nest-server-updating` - For updating @lenne.tech/nest-server versions
- `contributing-to-lt-framework` - When modifying `@lenne.tech/nest-server` itself and testing via `pnpm link`
- `/lt-dev:review` - General security review of branch diff
- `/lt-dev:backend:sec-review` - Security review after implementing endpoints or modifying auth/authz
- `/lt-dev:backend:sec-audit` - Full OWASP security audit for dependencies, config, and code

**In monorepo projects:**
- `projects/api/` or `packages/api/` → This skill
- `projects/app/` or `packages/app/` → `developing-lt-frontend`

## Dev Server Lifecycle

When starting the API for manual testing, debugging, or E2E tests: **prefer `lt dev up`** over `nest start` / `pnpm dev` directly. `lt dev up` serves the API under a stable HTTPS URL (`https://api.<slug>.localhost`) via Caddy, sets `BASE_URL`/`APP_URL`/`NSC__MONGOOSE__URI` automatically, and detaches into `<root>/.lt-dev/api.log`. Stop with `lt dev down`. For non-lt-projects (or when explicitly requested): use `run_in_background: true`, record the PID and stop only that process afterwards. Leaving dev servers orphaned blocks the Claude Code session ("Unfurling..."). Full rules: `managing-dev-servers` skill.

## Core Rules

### CLI-First Development

When creating new modules, objects, or adding properties, **use `lt server` CLI commands first** before writing code manually. The CLI generates complete, standards-compliant scaffolding with all decorators, imports, and module integration.

```bash
# Always add --noConfirm --skipLint for non-interactive execution
lt server module --name Product --controller Rest --noConfirm --skipLint \
  --prop-name-0 name --prop-type-0 string \
  --prop-name-1 price --prop-type-1 number

lt server object --name Address --noConfirm --skipLint \
  --prop-name-0 city --prop-type-0 string

lt server addProp --type Module --element User --noConfirm --skipLint \
  --prop-name-0 avatar --prop-type-0 string --prop-nullable-0 true
```

**After CLI scaffolding**, customize the generated code: business logic, security rules (`securityCheck`), descriptions, and custom methods.

**Complete flag reference: [reference/configuration.md](${CLAUDE_SKILL_DIR}/reference/configuration.md#property-flags-reference)**

### Security

These rules have no exceptions, because the decorators and `securityCheck()` are the access control itself; a weakened one exposes data to every caller.

1. Never remove or weaken `@Restricted()` or `@Roles()` decorators
2. Never modify `securityCheck()` to bypass security
3. Analyze permissions before writing tests, so each test uses a user the rules actually admit
4. Test with the least privileged authorized user, so a test cannot pass only because an admin was used
5. Verify decorator coverage with `lt server permissions` after creating modules
6. Values a tenant user writes (templates, placeholders, "credential from env" fields) resolve only an explicit allow-list, never `process.env` at large, because the platform environment holds every tenant's secrets (Rule 17)
7. Every server-side request to a user-entered URL passes an SSRF guard that refuses loopback, private, link-local (cloud metadata), CGNAT and ULA addresses and re-checks every redirect (Rule 18)
8. `@Roles` protects its controller only: a service that MCP tools, jobs or sockets call directly checks the role itself via `RequestContext.get()?.tenantRole` (Rule 19)
9. Every route is guarded by `@Roles()`: `@Roles(RoleEnum.ADMIN)` on the class as fallback, `@Roles(RoleEnum.S_EVERYONE)` for a public route. `@Restricted()` is field-level and never guards a route up to nest-server 12.16.x, so a controller with only `@Restricted()` is public; from 12.17.0 it is a fallback reported at boot. Handler roles add to the class's (`security.routeRoles.combine: 'extend'`); a stricter handler declares `@Roles(..., { combine: 'override' })`, an AI tool takes a route's roles via `rolesOfRoute()` ("Permission Hierarchy" in security-rules.md)

**Complete security rules: [reference/security-rules.md](${CLAUDE_SKILL_DIR}/reference/security-rules.md)** | **OWASP checklist: [reference/owasp-checklist.md](${CLAUDE_SKILL_DIR}/reference/owasp-checklist.md)**

### Types and Logging

- **`any` is the last resort**, in tests too. An explicit type never means `: any`: find the type (model, input,
  `ServiceOptions`, generated or framework type) or write `unknown` and narrow it. In API tests annotate the expected
  shape, `const res: User = await testHelper.rest(…)`, because `rest()` and `graphQl()` return `Promise<any>`. The
  rare `any` that stays carries `// oxlint-disable-next-line typescript/no-explicit-any -- <reason>`. In nest-server
  itself and in project modules built for reuse, an `any` stays only at an extension point projects foreseeably fill
  with shapes of their own (a generic with a constraint is often the better tool); everything else is typed. In
  nest-server an `any` in an exported signature is narrowed only as a planned MINOR with a migration guide, because
  every project pins it exactly. A test that breaks on a narrower type is checked: its types are adjusted where they
  pinned a wrong assumption, its assertions never get weaker, and where it shows a real need the code stays flexible.
  **[reference/typescript-conventions.md](${CLAUDE_SKILL_DIR}/reference/typescript-conventions.md#any-is-the-last-resort)**
- **Server code logs through Nest's `Logger`, never `console.*`**, because only the Logger obeys the log levels. Where
  `config.env.ts` applies `resolveLogLevels()` (starter since November 2026), every level prints locally and deployed
  stages print `log`, `warn`, `error` and `fatal` (`NEST_LOG_LEVEL=debug` for one deployment). Without it Nest prints
  `debug` on every stage, so a `logger.debug` line holds nothing that may not appear in production logs. A
  `console.debug` prints in production either way. `private readonly logger = new Logger(ProductService.name)`, then
  `logger.debug()` for diagnostics in dev and test, `logger.warn()` / `logger.error()` for what an operator must see,
  `logger.log()` for rare operational events. Never log secrets, passwords, tokens, whole inputs or user objects; log
  ids and the fields that decide the outcome. `console.*` stays only where no Nest logger exists or output is the
  point: `main.ts` and `config.env.ts`, CLI and build scripts, migrations, test setup and test infrastructure. A
  `console.error` in a catch becomes `logger.error` with the same information (message, stack, the fields the handler
  reads), never a deleted line that leaves the catch silent.
- **Code is written in English by default**: names of variables, functions, types, files and tests, and every comment. An
  explicit rule for another language wins: from the user, in the project's own files (such as its `CLAUDE.md`), or
  machine-wide or team-wide. Existing code in another language alone is no such rule. Text people read keeps its
  language: mails, translated error messages, and API descriptions as `ENGLISH (DEUTSCH)`. Existing names are not
  renamed in passing, and a stored field, API property or enum value never without a migration.
- **Suppression comments only where they are right** (`eslint-disable`, `oxlint-disable`, `@ts-ignore`): fix the
  cause first; otherwise `-next-line` with the one rule named, `@ts-expect-error` instead of `@ts-ignore`, the reason
  after `--` on the line, never to turn a red `check` green.
  **[reference/typescript-conventions.md](${CLAUDE_SKILL_DIR}/reference/typescript-conventions.md#suppression-comments-are-the-last-resort-too)**
- **Markers and rule violations in a file you change are resolved in the same task** (`TODO`, `FIXME`, `HACK`, `XXX`,
  an `any`, a raw `console.*`, an unjustified suppression) when the solution is fully at hand: the marker says what to
  do, the code and the information are there, a precondition it names is verifiable, and no decision of the user is
  needed. A fix that changes behaviour gets a test and is named in the report with file and line; one that would
  change permissions, tenant scoping or authentication, delete data or trigger an external effect (mail, payment,
  webhook) needs the developer's yes and goes into the report with the ready fix. The rest is named in the report with
  what is missing. Only files the change edits by hand count, not a formatter or `lt server convert-esm` rewrite, and
  never the vendored core or generated files; above 20 such items in one task, only the change's own lines are fixed
  and the report gives the count per file.
- **Debug output is temporary.** Output added to chase a bug is removed before the task ends, or kept as
  `logger.debug()` where it stays useful and logs nothing sensitive. Before reporting, both of these return nothing
  outside the exceptions above: `git diff -U0 "$(git merge-base HEAD origin/<base branch>)" | grep -E '^\+.*console\.'`
  (the merge base, so commits of the task count too) and, for new files,
  `git ls-files --others --exclude-standard | xargs grep -n 'console\.' /dev/null`.

### Prefer CrudService Over Direct Model Access (Informed-Trade-off Pattern — Rule 14)

**Prefer CrudService methods over direct access to your own Mongoose Model** (`this.mainDbModel.xxx` / `this.<modelName>Model.xxx` inside the owning Service). Direct own-Model access is an instance of the [Informed-Trade-off Pattern](${CLAUDE_SKILL_DIR}/reference/informed-trade-off-pattern.md) (see also `reference/security-rules.md` Rule 14): allowed with a good reason, but every use must be analyzed for unintentionally bypassed processes, skipped authorization, or missing side-effects.

```typescript
// AVOID - Direct model access bypasses security and permissions
const product = await this.productModel.findOne({ _id: id });
const users = await this.mainDbModel.find({ active: true });
await this.orderModel.updateOne({ _id: id }, { status: 'done' });

// PREFERRED - CrudService methods handle security, permissions, population
const product = await this.findOne({ id }, serviceOptions);
const users = await this.find({ filterQuery: { active: true }, currentUser });
await this.update(id, input, serviceOptions);
await this.userService.findOne({ id: userId }, { currentUser });
```

**Why CrudService first:**
- `checkRestricted()` enforces field-level `@Restricted` permissions (set via `@UnifiedField({ roles })`) — direct model access bypasses this
- Handles population, filtering, validation, and sanitization automatically
- `@Roles` is enforced by RolesGuard at controller level; field-level `@Restricted` goes through `checkRestricted()` in the service layer

**Legitimate reasons to opt out (direct own-Model access):**
- MongoDB atomic operators (`$push`, `$pull`, `$inc`, `$addToSet`) via `findByIdAndUpdate` — CrudService.update() doesn't expose these
- Aggregation pipelines (`.aggregate([...])`) for reporting/stats
- Setting internal fields that CrudService doesn't expose (password hashes, verification tokens, internal flags)
- Bulk operations (`bulkWrite`, `insertMany`, `deleteMany`) for migrations or cleanup
- Performance hot-paths where `process()` overhead is measurable
- SubDocument array operations that must avoid Proxy/process() (Rule 9)

**Mandatory check before every direct own-Model access — ensure nothing is unintentionally bypassed or a side-effect is missed:**
1. **Authorization still covered?** `checkRestricted()` is skipped. If the result reaches a user and the Model has role-restricted `@UnifiedField({ roles })` fields: either follow up with `super.update(id, {}, serviceOptions)` to run the pipeline, or manually apply the filter.
2. **Input validation still covered?** `process()` is skipped. Validate any service-built payload shapes explicitly.
3. **Side-effects still fired?** Events/hooks dispatched by CrudService are skipped — trigger manually if downstream code depends on them (relation updates, cache invalidation, notifications).
4. **Mixing consistency?** Direct access mixed with CrudService calls in the same method creates divergent code paths — note when intentional.

**Documentation in code:** comment the reason + which CrudService logic is safely bypassed OR manually replicated. Preferred follow-up patterns:
- Atomic op + full pipeline rerun: `this.mainDbModel.findByIdAndUpdate(id, { $push: {...} }); await super.update(id, {}, serviceOptions);`
- Direct query + framework helper: `const doc = await this.mainDbModel.findById(id).exec(); return this.processResult(doc, serviceOptions);` (`processResult` runs population + `prepareOutput`/secret removal but requires YOU to authorize upstream)
- Aggregation with hydration: `const raw = await this.mainDbModel.aggregate(pipeline); return raw.map(r => this.mainModelConstructor.map(r));` or `raw.map(r => this.mainDbModel.hydrate(r))`.

**`Force` and `Raw` variants — Rule 15:** every CrudService method has `*Force` (disables `checkRights` + `removeSecrets` + RoleGuard) and `*Raw` (additionally disables `prepareInput`/`prepareOutput` entirely) variants. Use `getForce`/`findForce`/`createForce`/etc. for system-internal flows where no user exists. **Results may contain passwords, tokens, and hidden fields** — they must not reach a user response without explicit field stripping, because these variants skip `removeSecrets`. `*Raw` returns closest-to-DB shape, no translations, no type mapping. See `reference/security-rules.md` Rule 15.

**Native driver access — Rules 5-6:** `mainDbModel.collection` and `mainDbModel.db` are blocked at the type level via `SafeModel<T>`. Use `this.getNativeCollection(reason)` or `this.getNativeConnection(reason)` — both require ≥20-char reasons and log `[SECURITY]` warnings. Bypasses ALL Mongoose plugins.

**Informed-Trade-off Pattern:** several framework conventions have a standard safe path AND an opt-out for good reasons. Opt-outs require: (1) a documented reason in code, (2) analysis of what the standard path does that the opt-out skips, (3) either safe-skip justification or manual replication of bypassed logic. Applies to: foreign `@InjectModel` (Rule 12), plain-object responses (Rule 13), direct own-Model access (Rule 14), `Force`/`Raw` variants (Rule 15), native-driver access (Rules 5-6), deprecated-API use (Deprecation-scan phase). Full pattern definition: [`reference/informed-trade-off-pattern.md`](${CLAUDE_SKILL_DIR}/reference/informed-trade-off-pattern.md).

**Foreign Model Rule — Rule 12 instance of the Informed-Trade-off Pattern (applies ONLY to Models that do NOT belong to this Service):** `@InjectModel(X.name)` for the Service's OWN primary Model (passed to `super({ mainDbModel })`) is the standard pattern — no extra requirements. Injecting any OTHER Model is allowed but requires (1) good reason in a code comment, (2) analysis of the corresponding Service (`securityCheck()`, `@Restricted`/`@Roles`, ownership, field filtering, hooks, events, side-effects). See `reference/security-rules.md` Rule 12.

**Model Instances vs. Plain Objects — Rule 13 instance of the Informed-Trade-off Pattern:** the `CheckSecurityInterceptor` calls each response object's `securityCheck(user, force)` after the controller returns. Plain objects (from `.lean()`, `toObject()`, spreads `{ ...doc }`, raw `aggregate()` output, native-driver results) **lose the Model-specific `securityCheck` logic** — ownership checks and role-based field clearing do not run. Framework `removeSecrets()` still strips configured `secretFields` and `processDeep` still recurses to nested Model instances, so plain objects are a trade-off, not an automatic leak. See `reference/security-rules.md` Rule 13. Rule 12 and Rule 13 share the same bypass vectors on `securityCheck`; a single call site can hit both.

**`CoreModel.securityCheck` default `return this` is intentional** when the Model has nothing to filter. Before accepting a trivial implementation, **actively evaluate** whether `securityCheck` is the only place where required authorization can live — ownership-based field visibility, relationship-based visibility, state-dependent exposure, conditional record hiding (`return undefined` in list responses), cross-field visibility rules. None of these can be expressed via `@Roles`/`@Restricted`/controller guards.

**Details: [reference/framework-guide.md](${CLAUDE_SKILL_DIR}/reference/framework-guide.md#prefer-crudservice-over-direct-model-access)**

### Error Handling — Always Use `ErrorCode`

**Throw NestJS exceptions with an `ErrorCode`, not a raw string message.** Every project uses the framework's structured `ErrorCode` registry (`src/core/modules/error-code/`), because a raw string carries no stable code for the client and cannot be translated.

```typescript
// WRONG — raw string, no code, not translatable
throw new NotFoundException('Buyer not found');
throw new BadRequestException('Invalid ObjectId format');

// CORRECT — typed code with #CODE: marker + auto-translation
import { ErrorCode } from '../../common/errors/project-errors';
throw new NotFoundException(ErrorCode.RESOURCE_NOT_FOUND);
throw new BadRequestException(ErrorCode.INVALID_FIELD_FORMAT);
```

**Mandatory baseline per project:**
1. `src/server/common/errors/project-errors.ts` with `ProjectErrors` registry + `ErrorCode = mergeErrorCodes(ProjectErrors)` export
2. `errorCode: { additionalErrorRegistry: ProjectErrors }` in EVERY env block of `src/config.env.ts`
3. Import `ErrorCode` from the project file (NOT from `@lenne.tech/nest-server`) to get LTNS_* + PROJ_* combined
4. Reuse `LTNS_*` core codes when generic (not-found, validation, unauthorized); define `PROJ_XXXX` only for domain-specific semantics
5. Pick ONE project prefix (`PROJ_`, `APP_`, …) and never mix

**Complete rules, ranges, HTTP mapping & migration pattern: [reference/error-handling.md](${CLAUDE_SKILL_DIR}/reference/error-handling.md)** | **Integration scenarios: `src/core/modules/error-code/INTEGRATION-CHECKLIST.md`**

### Never Use `declare` Keyword

```typescript
// WRONG - Decorator won't work!
declare name: string;

// CORRECT
@UnifiedField({ description: 'Product name' })
name: string;
```

**Details: [reference/declare-keyword-warning.md](${CLAUDE_SKILL_DIR}/reference/declare-keyword-warning.md)**

### Description Management

Apply descriptions consistently to EVERY component (Model, CreateInput, UpdateInput, Objects, Class-level decorators). Format: `'English text'` or `'English (Deutsch)'` for German input.

**Complete guide: [reference/description-management.md](${CLAUDE_SKILL_DIR}/reference/description-management.md)**

## Quick Command Reference

```bash
# Create module (REST is default!) — always use --noConfirm --skipLint
lt server module --name Product --controller Rest --noConfirm --skipLint

# Create SubObject
lt server object --name Address --noConfirm --skipLint

# Add properties
lt server addProp --type Module --element User --noConfirm --skipLint

# New project
lt server create <server-name> --noConfirm

# Permissions report (audit @Roles, @Restricted, securityCheck)
lt server permissions --format html --open
lt server permissions --format json --output permissions.json
lt server permissions --failOnWarnings  # CI/CD mode
```

**API Style:** REST is default. Use `--controller GraphQL` only when explicitly requested.

**Complete configuration & property flags: [reference/configuration.md](${CLAUDE_SKILL_DIR}/reference/configuration.md)**

## TDD Recommendation

```
1. Detect test framework BEFORE writing or running any test (see below)
2. Write API tests FIRST (REST/GraphQL endpoint tests), plus MCP tests when MCP is enabled
3. Implement backend code until tests pass
4. Iterate until all tests green
5. Then proceed to frontend (E2E tests first)
```

### MCP Tests Next to API Tests

When MCP is present and enabled, API tests alone leave a second door untested. An MCP client reaches
the same services through its own authentication, role filter, sessions and error results. So every
change an MCP tool can reach gets MCP tests next to its API tests: `tools/list` per role,
`tools/call` allowed and refused, data isolation, invalid input. This applies in nest-server itself
always, and in a project when `ai.mcp` is enabled in `config.env.ts` or the project runs its own MCP
module.

**Details, detection and the test helper: [reference/mcp-integration.md → Automated MCP tests](${CLAUDE_SKILL_DIR}/reference/mcp-integration.md#automated-mcp-tests-required-when-mcp-is-enabled)**

### Detect Test Framework First

**Before writing or running any test**, detect which framework and import style the project uses. Vitest vs. Jest, plus `globals: true/false` in `vitest.config.ts`, determines whether `describe`/`it`/`expect` must be imported.

**Details: [reference/workflow-process.md](${CLAUDE_SKILL_DIR}/reference/workflow-process.md#phase-7-api-test-creation)**

For full TDD workflow orchestration, use `building-stories-with-tdd` skill.

### Test Cleanup

Every test run removes what it created, so the next run starts from a clean database:

```typescript
afterAll(async () => {
  await db.collection('entities').deleteMany({ createdBy: testUserId });
  await db.collection('users').deleteMany({ email: /@test\.com$/ });
});
```

**Use separate test database:** `app-test` instead of `app-dev`

### E2E Database Isolation — the shared-DB 401 flake

E2e specs run in **parallel forks** sharing **one** database. A spec that clears a GLOBAL collection
(BetterAuth's `jwks` signing keys, `users`, `session`, `ratelimitstates`, …) corrupts every parallel
file mid-run → **spurious 401** / missing data. It passes in isolation and only fails under the full
run, so it is routinely misdiagnosed as "just flaky — re-run it". **It is a real concurrency bug.**

Fix = **per-worker DB isolation**: `tests/setup.ts` (a `setupFiles` entry, runs per fork before
`config.env.ts`) appends the vitest pool id to the DB URI so each concurrent fork gets its own DB:

```typescript
if (process.env.MONGODB_URI && !/-w\d+(\?|$)/.test(process.env.MONGODB_URI)) {
  const poolId = process.env.VITEST_POOL_ID || process.env.VITEST_WORKER_ID || '0';
  process.env.MONGODB_URI = process.env.MONGODB_URI.replace(/(?<db>\/[^/?]+)(?<rest>\?|$)/, `$<db>-w${poolId}$<rest>`);
}
```

**And** the `db-lifecycle.reporter.ts` cleanup of other runs' DBs must be `isPidAlive` + age guarded —
an unconditional pattern-drop wipes a *concurrent* run's live databases.

**Full mechanism, cross-run-safety proof, anti-patterns, and a review checklist:
[reference/e2e-database-isolation.md](${CLAUDE_SKILL_DIR}/reference/e2e-database-isolation.md)**

## Framework Source Files (read before guessing)

**Read the actual source code** before assuming framework behavior; code written against a guessed API fails at runtime or silently skips framework logic. lenne.tech projects ship the framework source in one of two consumption modes:

- **npm mode** — `@lenne.tech/nest-server` installed as a dependency. Source lives in `node_modules/@lenne.tech/nest-server/`.
- **vendored mode** — `src/core/VENDOR.md` exists in the api project. Source lives DIRECTLY in `<api-root>/src/core/` as first-class project code (no `@lenne.tech/nest-server` npm dependency). Detect via `test -f <api-root>/src/core/VENDOR.md`.

All paths in the table below use the npm-mode base. **In vendored projects, substitute**:
- `node_modules/@lenne.tech/nest-server/src/core/` → `src/core/`
- `node_modules/@lenne.tech/nest-server/src/core.module.ts` → `src/core/core.module.ts`
- `node_modules/@lenne.tech/nest-server/CLAUDE.md` → `src/core/VENDOR.md` (vendored projects document the baseline + local patches here instead)
- `node_modules/@lenne.tech/nest-server/FRAMEWORK-API.md` → same concept in upstream repo; vendored projects may copy it into `src/core/` during sync, else consult the upstream GitHub repo at the baseline tag recorded in `VENDOR.md`.
- `node_modules/@lenne.tech/nest-server/.claude/rules/` → not shipped into vendored projects; read from the upstream repo if needed.

Generated imports match the project mode, since the other mode's path does not resolve:
- npm: `import { CrudService } from '@lenne.tech/nest-server';`
- vendored: `import { CrudService } from '../../../core';` (relative depth varies by file location)

| File (in `node_modules/@lenne.tech/nest-server/`) | When to Read |
|---------------------------------------------------|-------------|
| `CLAUDE.md` | Start of any backend task — framework rules and architecture |
| `FRAMEWORK-API.md` | Quick API reference — all interfaces, method signatures |
| `src/core.module.ts` | Module registration, `CoreModule.forRoot()` parameters |
| `src/core/common/interfaces/server-options.interface.ts` | ALL config interfaces (`IServerOptions`, `IBetterAuth`, `ICoreModuleOverrides`) |
| `src/core/common/interfaces/service-options.interface.ts` | `ServiceOptions` interface for service method calls |
| `src/core/common/services/crud.service.ts` | CrudService base class — ALL services extend this |
| `src/core/common/helpers/route-roles.helper.ts` | How class and handler `@Roles()` combine for every guard (`security.routeRoles`, 12.17.0) |
| `src/core/common/helpers/route-self.helper.ts` | `S_SELF` on a route: which id it is checked against (12.17.0) |
| `src/core/modules/*/INTEGRATION-CHECKLIST.md` | Integration steps when extending core modules |
| `src/core/modules/*/README.md` | Per-module documentation and usage |
| `docs/REQUEST-LIFECYCLE.md` | Complete request flow, interceptors, decorators |
| `.claude/rules/` | 11 rule files (architecture, security, testing, modules, etc.) |

## Framework Essentials

- [ ] Read CrudService before modifying any Service
- [ ] **Prefer CrudService methods** (`this.findOne()`, `this.find()`, `this.update()`) over direct model access (`this.someModel.findOne()`, `mainDbModel.find()`) — direct model access only with comment explaining why
- [ ] Pass only `currentUser` to other Services, not the whole serviceOptions object (options such as `inputType` can be wrong for the callee)
- [ ] Check if CrudService already provides needed functionality
- [ ] **ALL exceptions use `ErrorCode`** from `src/server/common/errors/project-errors.ts` — zero raw-string `throw new XxxException('...')` outside tests
- [ ] Read `FRAMEWORK-API.md` for quick overview of available interfaces and methods

**Complete framework guide: [reference/framework-guide.md](${CLAUDE_SKILL_DIR}/reference/framework-guide.md)**

## Build Identity / Drift Detection

The starter's `meta` module exposes the running build at public `GET /meta`
(`S_EVERYONE`): `{ version, commit, environment, package, title }`. `version` is
the app semver (from `meta.json`); `commit` is the git SHA, read at runtime from
`process.env.APP_VERSION_COMMIT` (baked into the image at build time from the CI
commit SHA, `'unknown'` locally). The frontend compares its own baked commit
against `/meta.commit` to detect a drifted / stale deployment.

- Keep `/meta` public — the App must read it without auth to compare builds.
- `@lenne.tech/nest-server >= 11.27.0` exports a `getCommit()` helper and adds a
  build indicator (`commit`/`version`/`env`) to `/health-check`; on older
  versions the starter resolves the commit from `process.env` itself.
- When adding build/deploy config, pass `APP_VERSION_COMMIT` (= CI commit SHA) as
  a Docker build arg to the API image, else `/meta.commit` stays `'unknown'`.
- `@lenne.tech/nest-server >= 12.14.0` adds `getBuild()` and `composeVersion()`:
  with `APP_VERSION_BUILD` set, `/health-check` and the starter's `/meta` report
  `build` and `version` as `<Major>.<Minor>.<Build>`. The Dockerfile needs
  `ARG APP_VERSION_BUILD=` + `ENV APP_VERSION_BUILD=$APP_VERSION_BUILD` next to the commit.

**Version for people: `<Major>.<Minor>.<Build>`.** Next to the commit, the image carries the build
number `APP_VERSION_BUILD` (the project's CI pipeline counter, which the pipeline passes as a Docker build arg; the
lt-monorepo CI does so on TurboOps). Major.Minor come from the API's **`src/meta.json`** (the
starter's `config.env.ts` sets `IServerOptions.version` from it, and `MetaService` reads it for
`GET /meta`; `package.json` counts only where no config version is set) and are raised **by
hand, in the MR that warrants it**: Minor when users get something noticeably new (a new area, a
new kind of content or workflow), Major for a relaunch or a break with what users knew. Bug fixes
and small changes raise nothing; the build number grows anyway. Never add a release tool that
commits the version back (semantic-release with `@semantic-release/git`): the bot commit breaks
promotions dev → test → main and needs a token with write access.

## Workflow (7 Phases)

1. **Analysis & Planning** - Parse spec, derive the ordered work plan (these phases)
2. **SubObject Creation** - Create in dependency order
3. **Module Creation** - Create with all properties
4. **Inheritance Handling** - `<Name>CreateInput` extends `<Name>Input` and redeclares only required fields with `override`; with a custom parent model it includes the parent's required fields
5. **Description Management** - Extract from comments, apply everywhere
6. **Enum File Creation** - Manual creation in `src/server/common/enums/`
7. **API Test Creation** - Analyze permissions first, use least privileged user

**Complete workflow: [reference/workflow-process.md](${CLAUDE_SKILL_DIR}/reference/workflow-process.md)**

## Property Ordering

**ALL properties must be in alphabetical order** in Model, Input, and Output files.

## Permissions Report

The `@lenne.tech/nest-server` includes a built-in permissions scanner that audits `@Roles`, `@Restricted`, and `securityCheck()` usage across all modules.

- **CLI**: `lt server permissions` (generates MD/JSON/HTML report via AST scan — preferred)
- **Runtime**: Enable `permissions: true` in `config.env.ts` for a live dashboard at `GET /permissions`

The scanner detects: missing class-level `@Restricted`, endpoints without `@Roles`, models without `securityCheck()`, unrestricted fields, and unrestricted methods. **Use after creating new modules** to verify decorator coverage.

## Verification Checklist

- [ ] All components created with descriptions (Model + CreateInput + UpdateInput)
- [ ] Properties in alphabetical order
- [ ] Permission analysis BEFORE writing tests
- [ ] Least privileged user used in tests
- [ ] Security validation tests (401/403 failures)
- [ ] All thrown exceptions use typed `ErrorCode` keys (no raw string messages)
- [ ] Permissions report shows no new warnings (`lt server permissions --failOnWarnings`)
- [ ] Security review passed (`/lt-dev:backend:sec-review`)
- [ ] All tests pass

**Complete checklist: [reference/verification-checklist.md](${CLAUDE_SKILL_DIR}/reference/verification-checklist.md)**

## Reference Files

| Topic | File |
|-------|------|
| Permissions Report | Built-in: `lt server permissions` / `GET /permissions` |
| Choosing a Database (MongoDB, PostgreSQL, MySQL / MariaDB, SQL engine) | [reference/choosing-a-database.md](${CLAUDE_SKILL_DIR}/reference/choosing-a-database.md) |
| Service Health Check | [reference/service-health-check.md](${CLAUDE_SKILL_DIR}/reference/service-health-check.md) |
| Framework Guide | [reference/framework-guide.md](${CLAUDE_SKILL_DIR}/reference/framework-guide.md) |
| Configuration & Commands | [reference/configuration.md](${CLAUDE_SKILL_DIR}/reference/configuration.md) |
| Specification Format | [reference/reference.md](${CLAUDE_SKILL_DIR}/reference/reference.md) |
| Examples | [reference/examples.md](${CLAUDE_SKILL_DIR}/reference/examples.md) |
| Workflow Process | [reference/workflow-process.md](${CLAUDE_SKILL_DIR}/reference/workflow-process.md) |
| Description Management | [reference/description-management.md](${CLAUDE_SKILL_DIR}/reference/description-management.md) |
| Security Rules | [reference/security-rules.md](${CLAUDE_SKILL_DIR}/reference/security-rules.md) |
| Error Handling (ErrorCode) | [reference/error-handling.md](${CLAUDE_SKILL_DIR}/reference/error-handling.md) |
| OWASP Checklist | [reference/owasp-checklist.md](${CLAUDE_SKILL_DIR}/reference/owasp-checklist.md) |
| Declare Keyword Warning | [reference/declare-keyword-warning.md](${CLAUDE_SKILL_DIR}/reference/declare-keyword-warning.md) |
| Quality Review | [reference/quality-review.md](${CLAUDE_SKILL_DIR}/reference/quality-review.md) |
| Verification Checklist | [reference/verification-checklist.md](${CLAUDE_SKILL_DIR}/reference/verification-checklist.md) |
| TypeScript Conventions | [reference/typescript-conventions.md](${CLAUDE_SKILL_DIR}/reference/typescript-conventions.md) |
| AI Module Integration | [reference/ai-module-integration.md](${CLAUDE_SKILL_DIR}/reference/ai-module-integration.md) |
| MCP Integration | [reference/mcp-integration.md](${CLAUDE_SKILL_DIR}/reference/mcp-integration.md) |
| Image Variants (scaled public images with `sharp`, dimensions, hardening) | [reference/image-variants.md](${CLAUDE_SKILL_DIR}/reference/image-variants.md) |

## TypeScript Language Server (Recommended)

| Operation | Use Case |
|-----------|----------|
| `goToDefinition` | Find where a class/function/type is defined |
| `findReferences` | Find all usages of a symbol |
| `hover` | Get type info and documentation |
| `documentSymbol` | List all symbols in a file |
| `workspaceSymbol` | Search symbols across the project |
| `goToImplementation` | Find implementations of interfaces |
| `incomingCalls` / `outgoingCalls` | Analyze call dependencies |
