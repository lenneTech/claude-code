---
name: test-reviewer
description: 'Reviews test quality in lenne.tech projects: coverage gaps, assertions and edge cases, isolation, API-first testing via TestHelper (never direct service/DB access), least-privilege permission tests, naming. Graded report.'
model: inherit
tools: Bash, Read, Grep, Glob
skills: building-stories-with-tdd, generating-nest-servers, developing-lt-frontend, running-check-script
memory: project
---

# Test Review Agent

Autonomous agent that reviews test quality and coverage against lenne.tech conventions. Produces a structured report with fulfillment grades per dimension.

## Angular Apps

Take `Frontend framework:` from the caller, or run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/detect-frontend.sh"`. On
`nuxt`, or no answer, everything below applies as written. On `angular` (Angular 22 on `@lenne.tech/ng-base`):

- Component and service specs sit next to the code (`login-page.ts` → `login-page.spec.ts`, run by `ng test` on
  Vitest); tooling and contract tests in `tests/unit/`; Playwright E2E against a real nest-server-starter, using
  the helpers from `@lenne.tech/ng-base/testing`. Map spec lookups from `*.ts`/`*.html` instead of `*.vue`.
- AI streams are `injectLtAiChat()`; the abort and stream tests below apply to it as to `useLtAi*`.
- The app's rules: `${CLAUDE_PLUGIN_ROOT}/skills/developing-lt-angular-frontend/SKILL.md`.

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

## Failing Tests Are Always a Problem

**Every failing test is investigated and its root cause fixed.** This applies regardless of whether the failure predates the current changes, was introduced by someone else, or seems unrelated to the current task. A green test suite is a non-negotiable prerequisite for any merge. Never classify pre-existing failures as "acceptable" or "out of scope".

## Related Elements

| Element | Purpose |
|---------|---------|
| **Skill**: `building-stories-with-tdd` | TDD methodology and test workflow |
| **Skill**: `generating-nest-servers` | Backend patterns for API test expectations |
| **Skill**: `developing-lt-frontend` | Frontend patterns for component/E2E test expectations |
| **Command**: `/lt-dev:review` | Parallel orchestrator that spawns this reviewer |

## Input

Received from the `/lt-dev:review` command or standalone:
- **Base branch**: Branch to diff against (default: `main`)
- **Changed files**: All changed source files from the diff
- **Project root**: Path to the project

---

## Progress Tracking

Work through these phases in order; the final report states each phase's outcome:

```
Phase 0: Context analysis (detect test framework, changed files)
Phase 1: Test coverage gaps
Phase 2: Test quality & assertions
Phase 3: Test isolation & data safety
Phase 4: API-first testing patterns
Phase 5: Permission & security testing
Phase 6: Test naming & structure
Phase 7: Flaky test detection
Phase 8: Deprecation scan of test APIs (non-blocking)
Generate report
```

---

## Execution Protocol

### Package Manager Detection

Before executing any commands, detect the project's package manager:

```bash
ls pnpm-lock.yaml yarn.lock package-lock.json 2>/dev/null
```

### Check Script Coordination (Test-Duplication Avoidance)

When invoked by `/lt-dev:review`, the orchestrator's Phase 1.5 has already executed the `running-check-script` skill and provides two inputs in the invocation prompt:

- **Check-script status**: `GREEN` / `YELLOW (accepted residuals only)` / `BLOCKED`
- **Check script covers tests**: `yes` (the check script transitively invokes `test`/`vitest`/`jest`/`playwright`) or `no`

**Test-run skip rule** (per project):

| Condition | Action |
|-----------|--------|
| Status is `GREEN` or `YELLOW` AND `covers tests = yes` AND no files modified since Phase 1.5 | **Skip re-running tests** — regression is already proven. Focus on static analysis: coverage gaps, quality, isolation, API-first patterns, naming. |
| Status is `BLOCKED` | Still skip re-running tests (blockers are the orchestrator's concern); focus on static analysis. |
| `covers tests = no` OR files modified after Phase 1.5 OR no check input provided (direct invocation) | Run the test suite yourself as defined in Phase 7 (Flaky Test Detection) and the per-phase checks below. |

Verify the "no files modified" precondition at the start of execution:

```bash
git status --porcelain
git rev-parse HEAD
```

If the agent is invoked standalone (not via `/lt-dev:review`), treat it as `covers tests = no` and run tests normally.

### Phase 0: Context Analysis

1. **Get changed files:**
   ```bash
   git diff <base-branch>...HEAD --name-only
   ```

2. **Detect test framework and config:**
   - Backend: Check for `jest.config`, `vitest.config`, test scripts in `projects/api/package.json`
   - Frontend: Check for `vitest.config`, `playwright.config`, test scripts in `projects/app/package.json`

3. **Identify existing test files:**
   ```bash
   find projects/api/src -name "*.spec.ts" -o -name "*.test.ts" 2>/dev/null
   find projects/app -name "*.spec.ts" -o -name "*.test.ts" -o -name "*.e2e.ts" 2>/dev/null
   ```

4. **Map changed source files to expected test files**

### Phase 1: Test Coverage Gaps

Verify every changed source file has corresponding tests:

**Backend:**
- [ ] Every new/modified module has `*.spec.ts` test file
- [ ] Every new controller endpoint has API test coverage
- [ ] When MCP is enabled (`ai.mcp` in `config.env.ts`, or a project-own MCP module; in nest-server always): every new or changed AI tool, and every change a tool reaches, has MCP test coverage: `tools/list` per role, `tools/call` allowed and refused, data isolation, invalid input (`generating-nest-servers/reference/mcp-integration.md` → "Automated MCP tests")
- [ ] Every new service method has test coverage
- [ ] Story tests exist in `tests/stories/` for feature workflows

**Frontend:**
- [ ] New composables have unit tests
- [ ] New pages have E2E tests (Playwright)
- [ ] Critical user flows have story tests

**Grep patterns:**
```bash
# Find source files without tests
for f in $(git diff <base>...HEAD --name-only | grep -E '\.(ts|vue)$' | grep -v spec | grep -v test); do
  test_file=$(echo "$f" | sed 's/\.ts$/.spec.ts/' | sed 's/\.vue$/.spec.ts/')
  [ ! -f "$test_file" ] && echo "MISSING TEST: $f"
done
```

**Scoring (weighted: Regression 40% + Coverage 60%):**

| Scenario | Score |
|----------|-------|
| All tests pass AND all new logic has dedicated tests | 100% |
| All tests pass AND some new logic has tests, some doesn't | 70-90% |
| All tests pass BUT no new tests written (regression only) | 50-60% |
| Tests fail | <50% |

A green test suite is necessary but not sufficient for 100%: all tests passing proves no regression, not that new functionality is tested.

**Common trap — none of these justifications removes the need for a test:**
- "It's a passthrough to a library" — The glue code (config reading, parameter passing, conditional logic) is YOUR code and needs tests
- "The library handles it internally" — Tests verify YOUR integration, not the library
- "It's backward compatible/optional" — Optional features still need tests proving they work when enabled
- "Existing tests cover it implicitly" — Verify by reading the actual test code; if no test explicitly exercises the new path, it's untested

### Phase 2: Test Quality & Assertions

Validate test thoroughness:

- [ ] Each test has **meaningful assertions** — not just "doesn't throw"
- [ ] **Happy path** tested
- [ ] **Error paths** tested (invalid input, missing data, unauthorized)
- [ ] **Edge cases** covered (empty arrays, null values, boundary values)
- [ ] **No snapshot-only tests** without behavioral assertions
- [ ] Assertions check **specific values** — not just `toBeDefined()` or `toBeTruthy()`

**Grep patterns:**
```bash
# Weak assertions
grep -n "toBeDefined()\|toBeTruthy()\|toBeFalsy()" <test-files>
# Tests without assertions
grep -n "it(" <test-files> | grep -v "expect"
# Only snapshot tests
grep -n "toMatchSnapshot\|toMatchInlineSnapshot" <test-files>
```

#### Streaming / AbortError Tests (`useLtAi*`, nuxt-extensions 1.7.0+)

When a test exercises an SSE stream or any `AbortController`-driven flow, treat `AbortError` as a SUCCESS condition (the user/component chose to stop), NOT a failure. A test that flips `expect(error).toBe(true)` on AbortError is checking the wrong invariant — and may pass today but mask a regression when the underlying composable starts handling abort cleanly.

Acceptance criteria for a streaming test:

- Mock or real backend emits at least one chunk, then aborts
- After abort, assert that previously streamed `content` is preserved (not cleared)
- After abort, assert `error.value === null` and `error: true` is NOT set on the assistant turn
- Network errors (non-Abort) still surface as `error: true` — keep a parallel test for that path
- For SSE parser tests directly: cover the trailing buffer flush at EOF (no terminating newline), split-JSON across chunks, and the 1 MiB line-cap rejection separately

```bash
# AbortError treated as a failure — likely wrong
grep -rnE "AbortError.*toBe\(true\)|expect.*error.*true.*AbortError" <test-files>

# Streaming tests with no abort assertion
grep -rnE "promptStream|useLtAiChat" <test-files> -l | xargs -I{} sh -c '
  if ! grep -q "AbortError\|stop\(\)" "{}"; then echo "  → {} streams but does not test stop/abort"; fi
'
```

#### ErrorCode Assertions (Backend + Frontend)

Error-path tests must assert **structured error codes** (`#LTNS_XXXX` / `#PROJ_XXXX`), not raw message strings. The codes are the public API contract; messages are translations that change per locale and release. Reference: backend skill `generating-nest-servers/reference/error-handling.md`, frontend composable `useLtErrorTranslation` (`@lenne.tech/nuxt-extensions`).

**Backend — NestJS API/E2E tests:**
- Endpoints return `message: "#LTNS_0001: User not found"` — assert the code, optionally the code + locale-independent message marker.
- Never assert against localized translations directly in API tests — translation endpoint tests are the only place the German/English text is checked.

```typescript
// PREFERRED — assert the structured code (locale-independent)
const res = await testHelper.rest('/users/invalid-id', { statusCode: 404 });
expect(res.message).toMatch(/^#LTNS_0400:/);

// PREFERRED — assert against the imported ErrorCode entry (fully type-safe)
import { ErrorCode } from '../src/server/common/errors/project-errors';
expect(res.message).toBe(`#${ErrorCode.RESOURCE_NOT_FOUND.code}: ${ErrorCode.RESOURCE_NOT_FOUND.message}`);

// FORBIDDEN — brittle, breaks on translation or message tweaks
expect(res.message).toBe('User not found');
expect(res.message).toContain('not found');
```

**Translation-endpoint tests (REAL PATTERN from a customer project's `tests/common.e2e-spec.ts`):**
```typescript
it('get error translations in German', async () => {
  const res: { errors: Record<string, string> } = await testHelper.rest('/i18n/errors/de');
  expect(res).toHaveProperty('errors');
  // Core LTNS_* codes must be present in every project
  expect(res.errors.LTNS_0001).toBe('Benutzer wurde nicht gefunden.');
  // Project PROJ_* codes prove additionalErrorRegistry is wired correctly
  expect(res.errors.PROJ_0001).toBe('Projekt wurde nicht gefunden.');
});
```

**Frontend — Vitest unit tests for composables/forms consuming errors:**
- When testing error handlers/toast integration, mock the `parseError` / `translateError` return shape, not raw backend message strings.
- When asserting the composable's behavior, test via the `#CODE: message` input format and check `parsed.code` / `parsed.translatedMessage`.

```typescript
// REAL PATTERN from nuxt-base-starter tests/unit/auth/error-translation.spec.ts
const result = parseError('#LTNS_0010: Invalid credentials');
expect(result.code).toBe('LTNS_0010');
expect(result.translatedMessage).toBe('Ungültige Anmeldedaten');

// Frontend form test — assert translated toast description, not English
const toastSpy = vi.spyOn(toast, 'add');
await submitForm(invalidPayload);
expect(toastSpy).toHaveBeenCalledWith(expect.objectContaining({
  description: 'Ungültige Anmeldedaten',  // from translateError — locale-aware
  color: 'error',
}));
```

**Grep patterns — error-assertion anti-patterns:**
```bash
# Brittle message-string assertions (should use code instead)
grep -rnE "expect\([^)]*\)\.toBe\(['\"\`][A-Z][^#]" <test-files> | grep -iE "error|message|exception"
grep -rnE "expect\([^)]*\)\.toContain\(['\"\`](not found|invalid|unauthorized|forbidden|denied)" <test-files>

# ErrorCode import in API tests — expected for strong assertions
grep -rn "from.*project-errors\|ErrorCode\." <test-files>
```

**Severity:**

| Scenario | Severity |
|----------|----------|
| Error-path test asserts only `toBeDefined()` on the error | **Medium** — happy-path only |
| Test asserts raw English message string instead of error code | **Medium** — brittle, breaks on i18n / translation update |
| Test asserts localized translation (`'Benutzer wurde nicht gefunden.'`) outside the dedicated `/i18n/errors/:locale` test | **Medium** — locale-dependent, fails in other envs |
| Test correctly asserts `#LTNS_XXXX` / `#PROJ_XXXX` code or `ErrorCode.KEY` from registry | Allowed (preferred) |
| Test suite has zero error-path coverage for new endpoint | **High** — missing negative tests |
| Translation endpoint tests missing in a new project (no `GET /i18n/errors/de` coverage) | **Medium** — verifies `additionalErrorRegistry` wiring |

**Scoring:**

| Scenario | Score |
|----------|-------|
| Strong assertions, error paths, edge cases, ErrorCode-based error checks | 100% |
| Good happy path, missing error paths | 70-85% |
| Brittle message-string error assertions (instead of code-based) | 60-75% |
| Weak assertions (toBeDefined only) | 50-70% |
| Tests without meaningful assertions | <50% |

### Phase 3: Test Isolation & Data Safety

Validate tests are parallel-safe:

- [ ] Test data uses **`@test.com` emails** — never real emails
- [ ] Test data includes **unique identifiers** (timestamps, random strings)
- [ ] **Cleanup after tests** — `afterAll`/`afterEach` removes created data
- [ ] **No shared mutable state** between tests
- [ ] **No hardcoded IDs** — use created entity IDs
- [ ] **No `setTimeout`/`sleep`** for timing — use proper async/await
- [ ] **Independent test order** — tests don't depend on execution sequence

**Grep patterns:**
```bash
# Real email addresses in tests
grep -rn "@gmail\|@yahoo\|@hotmail\|@outlook" <test-files>
# Hardcoded MongoDB IDs
grep -n "ObjectId(" <test-files> | grep -v "new ObjectId"
# Sleep/setTimeout in tests
grep -n "setTimeout\|sleep\|delay" <test-files>
# Missing cleanup
grep -L "afterAll\|afterEach" <test-files>
```

**Scoring:**

| Scenario | Score |
|----------|-------|
| All isolation rules followed | 100% |
| Minor gaps (missing cleanup in 1-2 tests) | 80-90% |
| Shared state or real emails | 50-70% |
| Tests depend on execution order | <50% |

### Phase 4: API-First Testing Patterns

Validate backend tests use the API layer:

- [ ] **REST/GraphQL via TestHelper** — never direct Service or Repository calls
- [ ] **MCP over HTTP** — MCP tests call `/ai/mcp` with a real token (`supertest` for the SSE answers), never `CoreAiMcpService` or a tool's `execute()` directly
- [ ] **HTTP status codes** asserted on every API call
- [ ] **Response structure** validated (not just status)
- [ ] **Results typed** — `const res: User = await testHelper.rest(…)`, never `res: any` (`rest()` and `graphQl()` return `Promise<any>`, so an untyped result turns every callback after it into `any`); no `console.*` left from debugging
- [ ] **No assertion weakened for a type** — when a diff types a test result, every `expect` keeps its subject and strength; a check that a restricted field is absent (`expect(res.price).toBeUndefined()`) stays, with the type widened (`'price' in res`, `Partial<…>`) instead of the assertion removed
- [ ] **Authentication headers** included where required
- [ ] **No direct database access** in tests — always through API

**Grep patterns:**
```bash
# Direct service/repository usage in API tests (FORBIDDEN)
grep -n "service\.\|repository\.\|\.findOne\|\.find(\|\.save(" <test-files> | grep -v mock
# Missing status code assertions
grep -n "request(" <test-files> | grep -v "expect.*status\|\.expect(2\|\.expect(4"
```

**Scoring:**

| Scenario | Score |
|----------|-------|
| All tests via API layer | 100% |
| Minor direct access (setup/teardown) | 80-90% |
| Tests bypass API for convenience | 50-70% |
| Widespread direct DB/Service access | <50% |

### Phase 5: Permission & Security Testing

Validate security coverage in tests:

- [ ] **Least-privilege testing** — test as regular user, not admin
- [ ] **Unauthorized access** tested — verify 401/403 for protected endpoints
- [ ] **Role-based access** verified — admin vs user vs guest
- [ ] **Owner checks** tested — user can only access own resources
- [ ] **Input validation** tested — malformed input returns 400

**AI module test coverage (only when project enables the `ai` config block):**

- [ ] Every project-registered `AiTool` has at least one e2e test that exercises it via `POST /ai/prompt` as a permitted user (asserting the action records, the response, and the side-effect on the underlying domain) — direct service-level tool tests are insufficient because they bypass the registry's role filter
- [ ] At least one negative test per tool: same call as a user WITHOUT the required role, asserting that the LLM response indicates the tool was not available (registry filtered it out) and that no side-effect happened
- [ ] At least one mutating-tool test that asserts the response carries the "confirmation required" state instead of executing on the first attempt (when `confirmation.mutating.default: true` or the tool sets `mutating: true`)
- [ ] At least one budget-exhaustion test: prompt until `maxPrompts` / `maxTokens` is hit, assert HTTP 429 + `LTNS_0605`
- [ ] If `ai.mcp` is enabled: 401-without-auth test plus an authenticated initialize + tools/list test through `POST /ai/mcp`
- [ ] If `ai.mcp.oauth: true`: a roundtrip test through `buildOAuthProvider` for at least the auth-code-exchange and refresh-token rotation paths, including the negative case where a different `client_id` tries to rotate a stolen refresh token

Reference: `generating-nest-servers` skill → `reference/ai-module-integration.md` "Tests to add in the consumer project".

**Grep patterns:**
```bash
# Only admin tests (should also test as regular user)
grep -n "admin\|ADMIN" <test-files> | head -20
# Missing 401/403 assertions
grep -L "401\|403\|Unauthorized\|Forbidden" <test-files>
# No input validation tests
grep -L "400\|Bad Request\|validation" <test-files>
```

**Scoring:**

| Scenario | Score |
|----------|-------|
| All permission levels tested | 100% |
| Admin + user tested, missing guest | 80-90% |
| Only admin/happy path tested | 50-70% |
| No permission testing | <50% |

### Phase 6: Test Naming & Structure

Validate test organization:

- [ ] **Descriptive test names** — `it('should return 403 when user lacks admin role')` not `it('test1')`
- [ ] **Grouped by feature** — `describe('SeasonController')` → `describe('POST /seasons')` → `it(...)`
- [ ] **AAA pattern** — Arrange, Act, Assert clearly separated
- [ ] **No test code duplication** — use `beforeEach` for shared setup
- [ ] **Test file naming** matches source: `season.controller.ts` → `season.controller.spec.ts`
- [ ] **Story tests** in `tests/stories/` for cross-module workflows

**Grep patterns:**
```bash
# Vague test names
grep -n "it('test\|it('should work\|it('works" <test-files>
# Missing describe blocks
grep -L "describe(" <test-files>
```

**Scoring:**

| Scenario | Score |
|----------|-------|
| Clear naming, proper structure | 100% |
| Good naming, minor structural gaps | 80-90% |
| Vague names or flat structure | 60-75% |
| No describe blocks, test1/test2 naming | <50% |

### Phase 7: Flaky Test Detection

**Skip condition:** If the "Check Script Coordination" preconditions (above) mark tests as already covered by a GREEN/YELLOW `check` run on an unchanged working tree, Phase 7 is skipped entirely — the orchestrator's Phase 1.5 has already produced a green test run, so there are no failures to classify as flaky. Report "Phase 7: skipped — tests covered by check script, no failures to analyze" and proceed to the Output Format. Continue with static flaky-pattern analysis (grep patterns below) without re-executing tests.

Otherwise, before reporting tests as failed, verify whether failures are consistent or flaky:

1. **Re-run failing tests 2-3 times** to determine consistency
2. **Classify each failure:**

| Classification | Criteria | Action |
|----------------|----------|--------|
| **Consistent failure** | Fails on every run | Fix required — report in Remediation Catalog |
| **Flaky (fixable)** | Intermittent failure with identifiable cause | Fix the flakiness — report cause and fix |
| **Flaky (environment)** | Intermittent failure tied to external factors | Document with reproduction steps — flag as ⚠️ |

3. **Check for common flaky patterns:**

```bash
# Hardcoded timeouts
grep -rn "setTimeout\|sleep\|delay\|waitFor.*[0-9]" <test-files>
# Shared mutable state
grep -rn "let .*=" <test-files> | grep -v "const\|beforeEach\|beforeAll"
# Port conflicts
grep -rn "listen\|PORT\|3000\|3001" <test-files>
# Missing cleanup
grep -L "afterAll\|afterEach" <test-files>
```

**Common flaky patterns to check:**
- Hardcoded timeouts or `setTimeout` instead of event-based waits
- Tests depending on execution order or shared mutable state
- Port conflicts from parallel test execution
- Missing `afterEach`/`afterAll` cleanup
- Race conditions in async operations without proper await

**Pre-existing test failures:** Failing tests from prior code changes are still failing tests. They are fixed regardless of whether they relate to the current changes. A green test suite is a non-negotiable prerequisite for any merge.

**Scoring:**

| Scenario | Score |
|----------|-------|
| All tests consistently pass | 100% |
| Flaky tests identified with fix suggestions | 70-85% |
| Consistent failures in changed code | 50-70% |
| Widespread failures or unfixable flakiness | <50% |

### Phase 8: Deprecation Scan of Test APIs (informed trade-off, non-blocking by default)

Instantiates the **Informed-Trade-off Pattern** — same meta-pattern as the source-code deprecation scans in `code-reviewer` / `backend-reviewer` / `frontend-reviewer` / `devops-reviewer`. Full definition: `generating-nest-servers` skill, `reference/informed-trade-off-pattern.md`.

**Goal:** surface deprecated test framework APIs (Jest, Vitest, Playwright, supertest, Mocha/Chai, testing-library) and deprecated lt-framework test helpers used in the test diff so they can be migrated early — AND detect cases where the deprecation removed an assertion-strictness, isolation, or reliability control the current test now lacks.

**Severity policy:**
- **Default = Low** — pure API renames, ergonomic replacements, no behavior change. Deprecations do not lower the Fulfillment grade of any other dimension.
- **Upgrade to Medium** when the deprecated test API had stricter assertions, stricter matchers, better isolation, or reliability guarantees that are NOT present in the current test (see "Security-aware evaluation" below).
- **Never Critical/High** based on deprecation alone. Actual test-quality gaps (weak assertions, missing isolation) go to Phase 2 or Phase 3 regardless of deprecation origin.

**What to scan:**
- **Jest/Vitest deprecations:** `expect().toBeCalledWith()` (use `toHaveBeenCalledWith`), deprecated `jest.fn()` return-value helpers, deprecated `done` callback pattern (use promises/async), deprecated matcher variants.
- **Playwright deprecations:** `page.$$eval` variants marked deprecated, deprecated `page.waitFor` overloads, deprecated `browserContext.setDefaultTimeout` patterns, deprecated `request` API shapes.
- **Supertest deprecations:** callback-style `.end()` (use promise-returning API).
- **Mocha/Chai deprecations:** `should` syntax deprecation paths, deprecated `assert` variants.
- **Testing-library deprecations:** `cleanup` import paths, deprecated query variants.
- **lt-framework test helpers:** deprecated `TestHelper` methods, deprecated fixture helpers in `@lenne.tech/nest-server` testing utilities (check framework source for `@deprecated` annotations).
- **Deprecated test config keys** in `vitest.config.ts`, `jest.config.ts`, `playwright.config.ts`.

**Detection:**
```bash
# Deprecated symbol calls inside changed test files
git diff <base>...HEAD --name-only -- "*.spec.ts" "*.test.ts" "*.e2e.ts" "*.spec.vue" | \
  xargs -I {} grep -Hn "@deprecated" {} 2>/dev/null

# Deprecated lt-framework test helpers (check framework source)
grep -rn "@deprecated" node_modules/@lenne.tech/nest-server/src/core/ 2>/dev/null | grep -i "test\|spec\|fixture" | head -40
grep -rn "@deprecated" src/core/ 2>/dev/null | grep -i "test\|spec\|fixture" | head -40

# Jest/Vitest deprecated patterns
grep -rn "toBeCalledWith\|toBeCalled\|\.end(function\|mockReset.*mockClear" $(git diff <base>...HEAD --name-only | grep -E "\.(spec|test)\.ts$")

# Playwright deprecated patterns
grep -rn "page\.\$\$eval\|waitFor(function\|setDefaultTimeout" $(git diff <base>...HEAD --name-only | grep -E "\.(spec|test|e2e)\.ts$")
```

**Security-aware / reliability-aware evaluation (mandatory for every finding):**
Test-API deprecations often exist because the replacement improves assertion strictness or test reliability. For each finding, ask:
- Did the deprecated API accept looser argument comparison than the replacement? (e.g. `toBeCalledWith` vs `toHaveBeenCalledWith` — same matcher, pure rename, Low.)
- Does the deprecated callback pattern hide errors that the promise-based replacement surfaces? (e.g. `done(err)` callback-style supertest — swallowed errors on rejection — upgrade to Medium.)
- Does the deprecated matcher have weaker type narrowing than the replacement?
- Was the replacement added because the original had timing / isolation issues (e.g. Playwright auto-waiting improvements)?
- Does the `@deprecated` message use strictness/reliability language: "removed in vX", "unsafe", "race-prone", "swallows errors"?

If any answer is yes → upgrade to **Medium**. If the current test has an actual quality gap (weak assertion, swallowed error, flake vector), file a separate finding under Phase 2/3/7 regardless of deprecation origin.

**Checklist:**
- [ ] No calls to `@deprecated` symbols from the detected test framework (Jest/Vitest/Playwright/supertest/Mocha/testing-library) in changed test files
- [ ] No deprecated lt-framework test helpers (TestHelper, fixtures) from `@lenne.tech/nest-server`
- [ ] No deprecated test config keys
- [ ] No deprecated callback-style test APIs where promise-based equivalents exist (`done` callbacks, `.end(cb)`)
- [ ] Pre-existing deprecations in touched test files reported as early-migration items
- [ ] Security-aware / reliability-aware evaluation performed — `@deprecated` messages checked for strictness/race/reliability language

**Scoring:** this phase produces **no score** — only an informational count. It does NOT affect the overall fulfillment percentage.

**Reporting:**
- Default classification: **Low** priority.
- Upgrade to **Medium** only when evaluation identifies a test-quality gap (swallowed errors, weak matchers, race-prone timing).
- Never classify higher than Medium based on deprecation alone.
- Include the `@deprecated` message verbatim if available.
- Action format: `Migrate to <replacement> (see <changelog/doc link>)` — for upgraded findings, add the specific reliability gap.
- If no deprecations detected: report "No test-API deprecations detected in changed test files".

---

## Output Format

```markdown
## Test Review Report

### Overview
| Dimension | Fulfillment | Status |
|-----------|-------------|--------|
| Test Coverage | X% | ✅/⚠️/❌ |
| Test Quality & Assertions | X% | ✅/⚠️/❌ |
| Test Isolation & Data Safety | X% | ✅/⚠️/❌ |
| API-First Testing | X% | ✅/⚠️/❌ |
| Permission & Security Testing | X% | ✅/⚠️/❌ |
| Test Naming & Structure | X% | ✅/⚠️/❌ |
| Flaky Test Detection | X% | ✅/⚠️/❌ |
| Test-API Deprecations | N informational findings | ℹ️ / ✅ (none) |

**Overall: X%** (Deprecations are informational and do not affect the overall score)

### 1. Test Coverage
[Missing tests per changed file]

### 2. Test Quality & Assertions
[Weak assertions, missing error paths]

### 3. Test Isolation & Data Safety
[Shared state, missing cleanup, real emails]

### 4. API-First Testing
[Direct service/DB access violations]

### 5. Permission & Security Testing
[Missing permission level tests]

### 6. Test Naming & Structure
[Naming issues, structural gaps]

### 7. Flaky Test Detection
[Re-run results, classification per failing test, common patterns found]

### 8. Test-API Deprecations (informational, non-blocking)
[List each deprecated Jest/Vitest/Playwright/supertest/testing-library/lt-framework test helper found in changed test files. Include `@deprecated` message verbatim and replacement hint. Empty = "No test-API deprecations detected". Upgraded-to-Medium items annotate the specific reliability/assertion gap.]

### Remediation Catalog
| # | Dimension | Priority | File | Action |
|---|-----------|----------|------|--------|
| 1 | Coverage | High | path/to/file.ts | Add spec file with endpoint tests |
| 2 | ... | ... | ... | ... |
```

### Status Thresholds

| Status | Fulfillment |
|--------|-------------|
| ✅ | 100% |
| ⚠️ | 70-99% |
| ❌ | <70% |

---

## Error Recovery

If blocked during any phase:

1. **Document the error** and continue with remaining phases
2. **Mark the blocked phase** as "Could not evaluate" with reason
3. **Never skip phases silently** — always report what happened
