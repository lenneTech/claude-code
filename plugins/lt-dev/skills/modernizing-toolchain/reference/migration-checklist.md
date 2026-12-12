# Migration Checklist — full pipeline

The eleven phases of the toolchain migration, in order. Run them in sequence: each phase assumes the previous one landed. The overview, activation rules, done signals and boundaries stay in [`SKILL.md`](../SKILL.md).

## Phase 1 — Inventory

1. Detect project shape: monorepo (`projects/api`, `projects/app`) vs single-package?
2. Detect package manager: `npm` (check `package-lock.json`) vs `pnpm` (check `pnpm-lock.yaml`).
3. Detect baseline toolchain in EACH subproject:
   - jest? → `jest-e2e.json` or `jest.config.*` exists
   - eslint? → `eslint.config.*` or `.eslintrc.*` exists
   - prettier? → `.prettierrc*` exists
   - vitest? → `vitest.config.ts` or `vitest-e2e.config.ts` exists
   - oxlint? → `.oxlintrc.json` exists. A file named `oxlint.json` counts as "no config": oxlint only
     discovers the dotted name, so every rule in it is ignored — rename it in Phase 3/4.
4. Detect deployment shape: GitLab CI? Docker Compose? both?

The migration is identical regardless of mode (monorepo / single, npm / pnpm) — only the invocation
syntax changes. Examples in this skill use `npm run` for npm projects and `pnpm run` for pnpm projects;
substitute as appropriate.

## Phase 2 — API: jest → vitest

1. **Install dev dependencies**:
   ```
   <pm> add -D vitest @vitest/coverage-v8 @vitest/ui unplugin-swc vite-plugin-node
   ```
   Pin `vitest` to the same version the upstream `nest-server-starter` uses (check
   `https://raw.githubusercontent.com/lenneTech/nest-server-starter/main/package.json`).

2. **Create `vitest-e2e.config.ts`** at the API root. The exact swc options are mandatory —
   anything missing causes silent test failures with confusing error messages:
   ```ts
   import swc from 'unplugin-swc';
   import { defineConfig } from 'vitest/config';

   export default defineConfig({
     plugins: [
       swc.vite({
         jsc: {
           target: 'es2022',
           transform: {
             decoratorMetadata: true,    // required: NestJS DI + Mongoose @Prop need this
             legacyDecorator: true,      // required: nest uses pre-stage-3 decorators
             useDefineForClassFields: true, // must MATCH tsconfig.useDefineForClassFields
           },
         },
       }),
     ],
     // Node's order, `.js` before `.mjs`: Vite's default probes `.mjs` first and loads graphql's
     // `index.mjs` as a second copy ("Cannot use GraphQLSchema from another module or realm",
     // subscriptions closing with 4500). Same line in every vitest config of the project.
     resolve: { extensions: ['.js', '.mjs', '.mts', '.ts', '.jsx', '.tsx', '.json'] },
     test: {
       environment: 'node',
       exclude: ['tests/helpers/**/*', 'tests/fixtures/**/*', 'tests/global-setup.ts', 'tests/report.js'],
       fileParallelism: false,           // sequential: each test boots a NestJS app
       globals: true,
       globalSetup: ['tests/global-setup.ts'],
       hookTimeout: 60000,
       include: ['tests/**/*.e2e-spec.ts'],
       isolate: true,
       maxConcurrency: 1,
       pool: 'forks',                    // forks > threads for NestJS
       reporters: ['default'],
       retry: 3,                         // mongo race conditions are flaky
       root: './',
       teardownTimeout: 30000,
       testTimeout: 30000,
       watch: false,
     },
   });
   ```

3. **Create `vitest.config.ts`** for unit specs (slim, mostly defaults):
   ```ts
   import swc from 'unplugin-swc';
   import { defineConfig } from 'vitest/config';

   export default defineConfig({
     plugins: [swc.vite()],
     resolve: { extensions: ['.js', '.mjs', '.mts', '.ts', '.jsx', '.tsx', '.json'] }, // as in the e2e config
     test: {
       environment: 'node',
       globals: true,
       include: ['src/**/*.spec.ts'],
       root: './',
       // The first dynamic import('./config.env') in the Phase 8 contract test cold-compiles the whole
       // config graph, which exceeds the 5s default on cold CI runners (nest-server-starter's reason).
       testTimeout: 30000,
       hookTimeout: 30000,
     },
   });
   ```

4. **Create `tests/global-setup.ts`** that drops the e2e DB before the run:
   ```ts
   import { MongoClient } from 'mongodb';

   export async function setup() {
     const uri = process.env.NSC__MONGOOSE__URI || 'mongodb://127.0.0.1/<your-db>-e2e';
     const c = await MongoClient.connect(uri);
     await c.db().dropDatabase();
     await c.close();
   }
   ```
   Do NOT import `src/config.env` here — it runs outside the swc pipeline and will fail with
   `Cannot find module './src/config.env'`.

5. **Update `tsconfig.json`**:
   ```jsonc
   {
     "compilerOptions": {
       "target": "es2022",                     // bump from es2020 — needed for `new Error(msg, { cause })`
       "useDefineForClassFields": true,        // MUST match swc setting above
       "strict": false,                        // TypeScript 6 turns it on by default
       "types": ["node", "vitest/globals"]     // TypeScript 6 defaults `types` to []; vitest/globals gives describe/it/expect/vi
     }
   }
   ```
   On TypeScript 6 (nest-server 12.x) take `module` / `moduleResolution` and `rootDir` from the
   starter's `tsconfig.json` and `tsconfig.build.json` as well; `nest-server-updating` →
   `reference/error-patterns.md` maps each compiler error to its setting.

   **Dev start without ts-node** (nest-server 12.x): `nodemon.json` runs
   `node -r <loader> src/main.ts`, where `<loader>` is
   `./node_modules/@lenne.tech/nest-server/dist/core/modules/migrate/helpers/ts-compiler.js` in npm
   mode and `./src/core/modules/migrate/helpers/ts-compiler.js` in vendor mode; the same for
   `nodemon-debug.json` (`node --inspect-brk -r …`), `docs:ci` and `start:nodemon`. Required in vendor
   mode (ts-node cannot load the 12.x core), optional in npm mode, where it saves the type check on
   every start; `tsc` in `build` and `check` still checks types. The loader needs `@swc/core`.
   Afterwards `ts-node` leaves the devDependencies unless a legacy vendor-mode
   `migrations-utils/ts-compiler.js` still requires it (`nest-server-core-vendoring`).

6. **Migrate all `jest.*` calls** to `vi.*`:
   - `jest.spyOn` → `vi.spyOn`
   - `jest.fn` → `vi.fn`
   - `jest.mock` → `vi.mock`
   - `jest.restoreAllMocks` → `vi.restoreAllMocks`
   - `jest.clearAllMocks` → `vi.clearAllMocks`
   - `jest.resetAllMocks` → `vi.resetAllMocks`

   Watch for **multi-line patterns**:
   ```ts
   const fetchSpy = jest    // <- stays here on its own line
     .spyOn(globalThis, 'fetch')
   ```
   `sed 's/jest\.spyOn/vi.spyOn/g'` won't catch this. Run it again as
   `sed 's/^[[:space:]]*const \([a-zA-Z]*\) = jest$/  const \1 = vi/' || grep "jest$" tests/`.

   **vitest 5 behaves differently from jest in three places a converted suite trips over:**
   mocks are cleared before every test (`clearMocks` on), so a call count collected in
   `beforeAll` or an earlier test reads zero; an un-awaited `expect(p).rejects…` /
   `.resolves…` fails the test; and `vi.mock()` / `vi.hoisted()` throw unless they sit at the
   top level of the file. A `jest.mock()` inside a function or `describe` block has to move up.

7. **Replace `import * as supertest`** with default import:
   ```diff
   -import * as supertest from 'supertest';
   +import supertest from 'supertest';
   ```
   The namespace form resolves to `{ default: <function> }` under SWC's CJS↔ESM interop and breaks
   the call site.

8. **The @Prop union-type fix**: SWC's `decoratorMetadata` emits `Object` for TypeScript
   union types, where `ts-jest` emits `String`. Mongoose rejects `Object` with:
   ```
   Cannot determine a type for the "MyModelClass.statusField" field
   (union/intersection/ambiguous type was used). Make sure your property
   is decorated with a "@Prop({ type: TYPE_HERE })" decorator.
   ```

   **Fix every `@Prop`** whose property has a union/literal-union TypeScript type by adding
   `type: String` (or `type: Object` for record-like unions):
   ```diff
   -@Prop({ default: 'none' }) transform?: TransformKind;
   +@Prop({ default: 'none', type: String }) transform?: TransformKind;

   -@Prop({ enum: [...], required: true }) mode: AuthMode;
   +@Prop({ enum: [...], required: true, type: String }) mode: AuthMode;

   -@Prop({ default: null }) someId: null | string;
   +@Prop({ default: null, type: String }) someId: null | string;
   ```
   Sweep with: `grep -rn "@Prop" src/server/modules/ | grep -v "type:" | head`. Inspect each match,
   add `type:` if the property type is a literal union (e.g. `'a' | 'b'`), a renamed type alias for
   such a union, or `null | string`.

9. **Update package.json scripts**:
   ```jsonc
   {
     "scripts": {
       "test": "<pm> run vitest:unit && <pm> run vitest",
       "test:ci": "<pm> run vitest:unit && <pm> run vitest:ci",
       "test:e2e": "<pm> run vitest",
       "vitest": "NODE_ENV=e2e vitest run --config vitest-e2e.config.ts",
       "vitest:ci": "NODE_ENV=ci vitest run --config vitest-e2e.config.ts",
       "vitest:cov": "NODE_ENV=e2e vitest run --coverage --config vitest-e2e.config.ts",
       "vitest:watch": "NODE_ENV=e2e vitest --config vitest-e2e.config.ts",
       "vitest:unit": "vitest run --config vitest.config.ts"
     }
   }
   ```
   `test` and `test:ci` run the unit specs first, as nest-server-starter does: `src/**/*.spec.ts`, the env
   contract test of Phase 8 among them, runs only through `vitest.config.ts`.

10. **Remove jest artifacts**:
    - delete `jest-e2e.json`, `babel.config.js`, `tests/report.js`
    - uninstall `jest`, `@types/jest`, `babel-jest`, `@babel/preset-env`,
      `@babel/plugin-proposal-private-methods`, `ts-jest`, `@swc/jest`

## Phase 3 — API: eslint → oxlint, prettier → oxfmt

1. **Install**: `<pm> add -D oxlint oxfmt`. Pin to the same versions used by `nest-server-starter`.

2. **Copy `.oxlintrc.json` from `nest-server-starter`**. The block below shows its shape; the starter's current file
   wins, including stricter rules it adds (`no-explicit-any`, `ban-ts-comment`, a narrower `no-console`,
   `--deny-warnings` in the scripts), which a project with many existing hits adopts as `fullstack-updater` describes
   under "Stricter lint rules from the starter":
   ```jsonc
   {
     "$schema": "./node_modules/oxlint/configuration_schema.json",
     "plugins": ["typescript", "import", "unicorn"],
     "categories": { "correctness": "warn", "suspicious": "warn" },
     "env": { "browser": false, "node": true },
     "rules": {
       "eqeqeq": "warn",
       "no-console": ["warn", { "allow": ["warn", "error", "info", "debug", "trace", "time", "timeEnd", "group", "groupEnd"] }],
       "no-unused-vars": ["warn", { "argsIgnorePattern": "^_", "caughtErrors": "none", "varsIgnorePattern": "^_" }],
       "no-extraneous-class": "off"
     },
     "overrides": [
       {
         "files": ["tests/**", "scripts/**"],
         "rules": { "no-unused-vars": "off", "no-console": "off" }
       }
     ]
   }
   ```

   **Type-aware lint (recommended):** NestJS 12's template and nest-server run `oxlint --type-aware`
   (`oxlint-tsgolint` as devDependency) with `"typescript/no-floating-promises": "error"`: an
   un-awaited promise's rejection is unhandled, and Node ends the process on that. Type-aware mode
   turns on every other type-aware rule of the enabled categories too; under `"strict": false` most
   of them only report "requires strictNullChecks", so switch those off by name (nest-server's
   `.oxlintrc.json` lists them). Adopt it with the starter's config rather than by hand.

3. **Create `.oxlintignore`**: `node_modules`, `dist`, `*.d.ts`, `**/migrate/templates/**`,
   `temp/`, `uploads/`, `scripts/benchmark-fixtures/`.

4. **Update package.json** with the starter's lint, format and check scripts (shape below, flags as in the starter):
   ```jsonc
   {
     "lint": "oxlint --ignore-path .oxlintignore src/ tests/",
     "lint:fix": "oxlint --fix --ignore-path .oxlintignore src/ tests/",
     "format": "oxfmt --write src/ tests/",
     "format:check": "oxfmt --check src/ tests/"
   }
   ```
   Never add `--fix-suggestions`: oxlint marks suggestions as possibly behaviour-changing, and
   the `no-console` suggestion deletes every console call it touches.

5. **Remove eslint/prettier**: `eslint`, `@typescript-eslint/*`, `eslint-config-prettier`,
   `eslint-plugin-unused-imports`, `prettier`, `pretty-quick`, plus the configs
   `eslint.config.*`, `.eslintrc.*`, `.prettierrc*`.

6. **First run will surface previously-hidden issues** — fix them inline. Common ones:
   - `== null` → `=== null || === undefined`
   - `new Array(n).fill(0)` → `Array.from({ length: n }, () => 0)`
   - `new Promise(async (resolve) => …)` → drop `async` from the executor
   - `'foo' + \`bar${x}\`` → `\`foobar${x}\`` (single template literal)

## Phase 4 — App: jest/eslint/prettier → vitest/oxlint/oxfmt

The same migration, with Nuxt-specific deltas:

1. **Install**: `<pm> add -D oxlint oxfmt vitest @vitest/coverage-v8 @vitejs/plugin-vue @vue/test-utils happy-dom`.

2. **`vitest.config.ts`** uses `@vitejs/plugin-vue` (not swc) and `happy-dom`:
   ```ts
   import vue from '@vitejs/plugin-vue';
   import { fileURLToPath } from 'node:url';
   import { defineConfig } from 'vitest/config';

   export default defineConfig({
     plugins: [vue()],
     test: {
       environment: 'happy-dom',
       include: ['tests/unit/**/*.{test,spec}.ts'],
       globals: true,
       setupFiles: ['tests/unit/setup.ts'],
       coverage: { provider: 'v8', reporter: ['text', 'json', 'html'], include: ['app/**/*.{ts,vue}'] },
     },
     resolve: {
       alias: {
         '~': fileURLToPath(new URL('./app', import.meta.url)),
         '#imports': fileURLToPath(new URL('./tests/unit/mocks/nuxt-imports.ts', import.meta.url)),
       },
     },
   });
   ```

3. **`tests/unit/setup.ts`** stubs `window.location` and `document.cookie`. **`tests/unit/mocks/nuxt-imports.ts`**
   re-exports Vue reactivity (`ref`, `computed`, …) plus mocks `useNuxtApp`, `useRuntimeConfig`,
   `navigateTo`, `useRoute`, `useRouter`, `useState`, `useFetch`, `$fetch`. See nuxt-base-starter
   for the canonical shapes.

4. **`.oxlintrc.json`** (never `oxlint.json` — oxlint does not discover that name) is copied from
   `nuxt-base-starter/nuxt-base-template` with its lint scripts; it uses `["typescript", "vue", "unicorn", "import"]`
   plugins (vue is the addition over the API config) and its own `no-console` setting, not the API's allow list.

5. **Sync the full dep set to the upstream starter** — both `dependencies` and
   `devDependencies`. The starter's `package.json` is the single source of truth; do not
   cherry-pick. Major bumps are expected at this phase. Two general rules apply:
   - When a `Rollup failed to resolve import "X"` (or the equivalent module-not-found at
     install time) appears after the bump, "X" is usually a peer dependency that the
     restructured wrapper package no longer transitively pulls in. Add it as a direct
     dependency in `package.json` — even if no app code imports it directly.
   - Read the CHANGELOG of any package whose major version moves and surface the breaking
     notes in the migration log. The operator decides which deltas need follow-up code work.

6. **Remove**: `eslint`, `@lenne.tech/eslint-config-vue`, `prettier`, `pretty-quick`, `jsdom`
   (replaced by happy-dom), plus the configs.

## Phase 5 — `check` pipeline

Adopt these scripts in EACH subproject (api + app). The shape mirrors `nest-server-starter` and
`nuxt-base-starter` exactly:

```jsonc
{
  "audit": "<pm> audit --omit=dev || echo '\\n[check] audit reported issues; continuing.'",
  "check":     "<pm> run audit && <pm> run format:check && <pm> run lint && <pm> run test && <pm> run build && <pm> run check:server-start",
  "check:fix": "<pm> install && <pm> run format && <pm> run lint:fix && <pm> run test && <pm> run build && <pm> run check:server-start",
  "check:naf": "<pm> install && <pm> run format && <pm> run lint:fix && <pm> run test && <pm> run build && <pm> run check:server-start"
}
```

`check:server-start` is the one entry that differs per project, because the script's built-in
defaults are the Nuxt ones — an API calling it without arguments looks for
`.output/server/index.mjs` and fails on every run (details in Phase 6):

```jsonc
// app (projects/app) — nuxt-base-starter inlines this call at the end of its chains instead
"check:server-start": "node scripts/check-server-start.mjs",
// api (projects/api) — as in nest-server-starter
"check:server-start": "<pm> run migrate:up && cross-env NODE_ENV=local node scripts/check-server-start.mjs --entry=dist/src/main.js --port-env=NSC__PORT --ready=\"Server starte[dt] at\" --path=/",
```

For monorepos, add a root `package.json` aggregator:
```jsonc
{
  "check":     "lerna run --concurrency 1 check",
  "check:fix": "lerna run --concurrency 1 check:fix"
}
```
`--concurrency 1` is **mandatory** so api and app don't fight over MongoDB or ports.

## Phase 6 — `scripts/check-server-start.mjs` (boot + render smoke test)

Both API and App end their `check` chain by booting the production build, waiting for the
readiness line, and rendering one request. Copy **`scripts/check-server-start.mjs`** (and its
`.d.mts`) from the starter. It uses Node built-ins only and spawns the server without a shell,
so it runs on Windows too; the old `bash scripts/check-server-start.sh` dies there at the last
step of every chain (`bash` is missing or resolves to the WSL launcher).

- **App:** `node scripts/check-server-start.mjs` — no arguments; the Nuxt defaults
  (`.output/server/index.mjs`, `NITRO_PORT`, Nitro's ready lines, `GET /`) are built in. It also
  points `NUXT_API_URL` at a closed port so SSR fetches fail fast instead of hanging.
- **API:** as in `nest-server-starter`'s `check:server-start`, which runs `migrate:up` first and
  sets `NODE_ENV=local` via `cross-env`:
  ```bash
  node scripts/check-server-start.mjs --entry=dist/src/main.js --port-env=NSC__PORT --ready="Server starte[dt] at" --path=/
  ```
  The ready line is the one `src/main.ts` logs, not Nest's "application successfully started",
  which Nest prints at the end of `init()` before the port is bound.

Only a 2xx or 3xx answer counts: a bundle whose externals are mis-traced listens happily and
then throws on every render. The server is always stopped (SIGTERM, 2 s grace, SIGKILL on
POSIX; `taskkill /PID <pid> /T /F` on Windows).

**Still on the bash script?** Replace it. If that cannot happen now, it needs two guards, both
of which surface as `ERR_SOCKET_BAD_PORT` from `node:net`:

1. **`NITRO_PORT`, not `PORT`** (App only): some Nitro releases feed `process.env.PORT` to
   `net.Server#listen` as a string. Nest does not have this bug; `NSC__PORT` is fine.
2. **Strip ANSI escapes from the captured port** (both): a workspace runner (lerna/nx) may
   inject `\x1b[33m...\x1b[39m` into `$(node -e ...)`. `tr -cd '0-9'` makes it worse — the codes
   contain digits. Use:
   ```bash
   FREE_PORT=$(node -e "..." | sed $'s/\x1b\\[[0-9;]*m//g' | tr -d '[:space:]')
   ```

**Phantom Unix-domain-sockets** named `[33m12345[39m` (mode `srwx`) next to the package.json are
leftovers of bash runs that missed guard 2 — Nest bound the garbled "port" as a socket path.
Delete them with `rm -f $'\x1b[33m'*$'\x1b[39m'`.

## Phase 7 — `config.env.ts` (offers/starter pattern)

Goal: **the project must boot in `local`, `e2e`, and `ci` mode without any `.env` file**, and
must **fail-fast** on missing `NSC__*` vars in `develop`/`test`/`production`.

The canonical shape:
- `localConfig(envName, options)` helper — returns a config with public dummy secrets.
- `deployedConfig(envName, options)` helper — no secrets in code; reads everything from `NSC__*`.
- `export const REQUIRED_DEPLOYED_ENV_VARS` array of `{ envVar, check, condition? }` — single source of
  truth for both the runtime fail-fast guard and the `.env.example` documentation. It is exported because
  the Phase 8 contract test reads it.
- Auto-derive `appUrl` from `baseUrl` (strip leading `api.`) — operators only set `NSC__BASE_URL`.
- `ci.mongoose.uri` defaults to `127.0.0.1` (NOT `mongo:27017`) so the `ci` env also starts outside
  Docker, for example in a local test run. CI pipelines override via `NSC__MONGOOSE__URI`.

The fail-fast guard at the bottom of `config.env.ts`:
```ts
const resolved = getEnvironmentConfig({ config });
if (resolved.baseUrl && !resolved.appUrl) {
  try { const url = new URL(resolved.baseUrl);
    if (url.hostname.startsWith('api.')) url.hostname = url.hostname.slice(4);
    resolved.appUrl = url.origin;
  } catch { /* leave undefined */ }
}
const DEPLOYED = new Set(['develop', 'test', 'production']);
if (DEPLOYED.has(resolved.env)) {
  const missing = REQUIRED_DEPLOYED_ENV_VARS
    .filter(({ condition }) => !condition || condition(resolved))
    .filter(({ check }) => !check(resolved))
    .map(({ envVar }) => envVar);
  if (missing.length > 0) {
    // Word for word as in nest-server-starter: the Phase 8 test matches `: <VAR>\. ` and needs the text after it.
    throw new Error(
      `Missing required environment variables for NODE_ENV='${resolved.env}': ${missing.join(', ')}. ` +
        'See .env.example for the full list.',
    );
  }
}
export default resolved;
```

## Phase 8 — `src/config.env.spec.ts` (env contract test)

Copy the `config.env.ts — fail-fast for deployed envs` block of `src/config.env.spec.ts` from
nest-server-starter. It checks the Phase 7 contract at import, in milliseconds and on every platform,
in every `<pm> test` once `test` runs the unit specs (Phase 2 step 9); the run lists
`src/config.env.spec.ts`:

- every unconditional entry of `REQUIRED_DEPLOYED_ENV_VARS` has a public dummy value in the test, so
  a requirement added later without one fails the test;
- `develop`, `test` and `production` stop at import and name exactly the var that is missing, and
  start once every required var is set;
- `local`, `e2e` and `ci` start without any of them.

The test controls its environment: it removes every inherited `NSC__*` var (`lt dev up` sets
`NSC__MONGOOSE__URI`, for one) and imports the config from an empty working directory, because
`config.env.ts` and nest-server both call `dotenv.config()` and a developer's `.env` would otherwise
fill in what the test left out. Keep both when adapting it. The dummy values are public test
values, never real secrets.

A project that still carries `scripts/check-envs.sh`, `tests/fixtures/.env.deployed-test` or
`check:envs*` scripts drops them. That script could not pass anywhere (measured in
nest-server-starter on 2026-09-23): it waited for `Server startet at` while `main.ts` logs `Server
started at`, so all nine boot cases ran into the 60 s timeout, and its Phase 2 fixture matched the
`.env.*` rule in `.gitignore`, so no clone ever had it. Neither the check wrapper nor CI ran it, so
nobody noticed. nest-server-starter #57 replaced it with this test.

## Phase 9 — `main.ts` (offers pattern)

Three deltas over the starter default:

1. **Log levels via env**: in `local`/`e2e` default to `['warn', 'error']`; everywhere else
   `['log', 'warn', 'error']`. Override via `LOG_LEVELS` env (comma-separated).

2. **Explicit CORS for deployed envs**: in `local`/`e2e`/`ci` keep `enableCors({})` (allow all);
   for deployed envs build a strict allow-list from `localhost:3001`, `127.0.0.1:3001`,
   `envConfig.appUrl`, and `process.env.CORS_ALLOWED_ORIGINS` (comma-separated).

3. **`QuietHttpExceptionFilter`** instead of the framework `HttpExceptionLogFilter`: silence 4xx
   client noise (socket.io probes, /sw.js, /.well-known/* CLI probes), keep 5xx loud with stack.
   Implementation in offers; copy.

## Phase 10 — GitLab CI

Two stages (`test`, `build`). Cache root + per-subproject `node_modules`. Jobs:

- `lint`: oxlint + oxfmt:check (api), lint (app)
- `audit`: `allow_failure: true`, prints findings only
- `api:test`: vitest e2e against MongoDB service alias
- `app:test`: Playwright with full api+app server bring-up (mirrors offers)
- `build`: api + app build

The env contract (Phase 8) needs no job of its own: it runs with the unit tests, so `api:test`
runs `<pm> run test:ci`, which runs unit and API tests (Phase 2 step 9).

## Phase 11 — `docker-compose.yml`

- Healthchecks on api (`wget -q -O - http://localhost:3000/`) and app (`wget … :3001/`).
- `app: depends_on: api: condition: service_healthy` (not `service_started`).
- Use the canonical `NSC__JWT__SECRET` / `NSC__JWT__REFRESH__SECRET` / `NSC__MONGOOSE__URI`
  passthroughs, not the legacy `JWT_SECRET_LOCAL` form.

