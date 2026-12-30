---
description: Seven-phase production-readiness workflow for lt-stack projects. Full test suite with zero skips, flow coverage gaps, k6 load test, 9-pillar audit, iterative review, check and local CI pipeline validation, each fixed until green, then a final report.
argument-hint: '[--max-iterations=5] [--max-load-vus=10] [--include-soak] [--base=main] [--ci=gitlab|github|both] [--skip-step=N,M] [--phase=N,M]'
allowed-tools: Read, Edit, Write, Grep, Glob, Bash(git:*), Bash(echo:*), Bash(grep:*), Bash(wc:*), Bash(jq:*), Bash(yq:*), Bash(cat:*), Bash(ls:*), Bash(test:*), Bash(command:*), Bash(which:*), Bash(curl:*), Bash(node:*), Bash(pnpm run check:*), Bash(npm run check:*), Bash(yarn run check:*), Bash(pnpm check:*), Bash(npm check:*), Bash(yarn check:*), Bash(pnpm run lint:*), Bash(npm run lint:*), Bash(yarn run lint:*), Bash(pnpm run typecheck:*), Bash(npm run typecheck:*), Bash(yarn run typecheck:*), Bash(pnpm run build:*), Bash(npm run build:*), Bash(yarn run build:*), Bash(pnpm test:*), Bash(npm test:*), Bash(yarn test:*), Bash(pnpm run test:*), Bash(npm run test:*), Bash(yarn run test:*), Bash(npm run test:e2e:*), Bash(pnpm run test:e2e:*), Bash(yarn run test:e2e:*), Bash(npx playwright:*), Bash(pnpm exec playwright:*), Bash(npx vitest:*), Bash(pnpm audit:*), Bash(npm audit:*), Bash(yarn audit:*), Bash(pnpm update:*), Bash(npm update:*), Bash(yarn upgrade:*), Bash(pnpm add:*), Bash(npm install:*), Bash(yarn add:*), Bash(pnpm install:*), Bash(k6:*), Bash(brew install k6:*), Bash(brew install gitlab-runner:*), Bash(brew install act:*), Bash(gitlab-runner:*), Bash(act:*), Bash(docker:*), Bash(docker compose:*), Bash(docker-compose:*), Bash(lt dev:*), Bash(pkill:*), Bash(pgrep:*), Bash(mkdir:*), Bash(cp:*), Bash(mv:*), Bash(rm:*), Bash(diff:*), Agent, AskUserQuestion, Skill(lt-dev:review), SendMessage, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/change-provenance.sh:*), Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/change-provenance.sh":*), Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/discover-check-scripts.sh:*), Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/discover-check-scripts.sh":*), Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/peer-ledger.sh:*), Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/peer-ledger.sh":*)
disable-model-invocation: true
---

# Production Ready

End-to-end production-readiness workflow that gates a release on tests, coverage, load capacity, nine production pillars, code review, runnability, and CI pipeline parity — all locally, in a fixed order, with no skips.

> **Effort policy.** No `effort` in the frontmatter: the command runs at the session's level, so a developer who
> raises effort for a release it considers risky gets it here too. This gate cannot run in an eval (it needs a real
> stack), so the decision rests on the work it consists of: in every lt-dev measurement of that work (Opus 5.5,
> `plugins/lt-dev/evals`, 2026-09-25), code review of obvious and subtle defects, planning and module or feature
> builds, the default `medium` reached the quality of `high` and `xhigh`, which took 1.3 to more than 3 times as long. Pin a
> level only when a measurement shows it adds quality.

## When to Use This Command

- Final gate before tagging a release / deploying to production
- After completing a major feature where multiple subsystems changed
- Periodic hardening pass (e.g. monthly) on a long-lived project
- After resolving a customer-reported production incident, to prove the fix is durable

## Related Commands

| Command | Purpose |
|---------|---------|
| `/lt-dev:production-ready` | **This command** — full 7-phase production-readiness workflow |
| `/lt-dev:review` | Multi-reviewer code review; runs as Phase 5 of this command |
| `/lt-dev:check` | Runnability-only gate; runs as Phase 6 of this command |
| `/lt-dev:maintenance:maintain-pre-release` | Conservative pre-release dependency cleanup; useful before this command |
| `/lt-dev:backend:test-generate` | Generate backend tests; useful when Phase 2 surfaces gaps |

**Recommended sequence:** `maintain-pre-release` → `production-ready` → tag → deploy

---

## Architecture

This command is the **direct orchestrator**. The lt-dev agents carry no `Agent` tool and do not spawn further agents, so the command is the parallelisation / sequencing point.

```
/lt-dev:production-ready (this command)
│
│  Phase 0: Argument parsing, stack detection, phase plan
│
│  Phase 1: Full test suite (Unit + API + Frontend + Playwright)         ──┐
│  Phase 2: Flow coverage gap analysis & completion                        │
│  Phase 3: k6 load test (~10 VUs) + optimisation ladder                   │ All five phases
│  Phase 4: 9-pillar production-readiness audit + auto-remediation         │ delegated to the
│  Phase 6: pnpm run check iterate-until-green                             │ orchestrator agent
│  Phase 7: Local CI pipeline validation                                  ──┘
│
│  Phase 5 (between Phase 4 and Phase 6): /lt-dev:review iterate-until-clean
│         orchestrated DIRECTLY by this command (sub-agent cannot do it)
│
│  Phase 8 (after Phase 7): validating-changes-in-browser skill — final
│         user-eye browser walk with seeded accounts + ship-or-optimize gate
│
└── Final consolidated report
```

Phases run **sequentially** and in the **specified order**. Each phase must reach its terminal verdict before the next starts.

---

## Execution

Parse arguments from `$ARGUMENTS`:

- **`--max-iterations=N`** (default `5`): hard cap on iterate-until-green loops in every phase
- **`--max-load-vus=N`** (default `10`): k6 concurrency target
- **`--include-soak`** (default off): include the 30-minute k6 soak scenario
- **`--base=<branch>`** (default `main`): base for diff and `/lt-dev:review`
- **`--ci=<gitlab|github|both>`** (default detect): which CI system to validate locally
- **`--skip-step=N[,M]`**: bypass listed phases for this run (e.g. `--skip-step=7` when CI cannot be reproduced locally). **Skipped phases are clearly flagged in the final report — they do NOT count as PASS.**
- **`--phase=N[,M]`**: only run the listed phases (advanced; for re-running a single phase after a fix)

### Turn endings

After the Phase 0 scope confirmation, this command runs to completion without check-ins. A message without a tool call ends the turn and stops the run, so status notes and recommendations go in the same message as the next tool call, and work that does not depend on the user carries on; a passed phase is the cue to start the next one. The run stops only at the handoff points this command defines (the Phase 0 scope question, the hard stops listed in the Behaviour Summary, the Phase 8 ship-or-optimize gate, and the closing option question after the Final Consolidated Report), when a step is blocked by something only the user can resolve, or before a destructive or irreversible action that needs confirmation.

### Phase 0 — Setup

1. **Confirm scope with the user before starting** if `--phase` and `--skip-step` were both omitted. Use `AskUserQuestion` to confirm:
   - "About to run all 7 phases. This may take 30–90 minutes depending on project size and the soak scenario. Continue?" with options `Continue` / `Configure` / `Cancel`.
   - If `Configure`, ask for `--max-iterations`, `--include-soak`, and `--ci` overrides.
   - If `Cancel`, exit cleanly.
2. **Detect the stack** (backend / frontend / fullstack) and the package manager.
3. **Lay out the phase plan.** Work through these phases in order; the final report states each phase's outcome. Skipped phases stay in the plan with a clear `(skipped)` marker.
4. **Snapshot HEAD** for after-the-fact diff: `git rev-parse HEAD`. Save to scratch.

### Phase 1 — Full Test Suite

Spawn the orchestrator agent for Phase 1 only:

```
Agent tool with subagent_type "lt-dev:production-readiness-orchestrator":

  Phases: 1
  Base: <base-branch>
  Max iterations: <max-iterations>
  Project root: <pwd>
  Strict no-skip: true

  Goal:
  Make every test (Unit + API + Frontend + Playwright) pass with ZERO skips.
  Every it.skip / test.skip / xit / it.todo / @ts-ignore / eslint-disable in test
  files is a blocker. Iterate-until-green per the agent's protocol.

  Return:
  - The Phase 1 report block (canonical format from the agent)
  - List of converted skips
  - List of needs-human residuals (if any)
```

If the agent returns `Verdict: FAIL`, **stop the workflow** and surface the report. Do not proceed to Phase 2 — a project that cannot get its test suite green is not ready for any further hardening work.

The orchestrator's final message is its report, not proof that the phase is done; this holds for every phase it runs below. Compare it against the phase goal; when items are still open and no blocker is named, resume the same agent via `SendMessage` to its agent id, naming the open items. After two or three continuations on the same phase, stop and report the gap instead.

### Phase 2 — Flow Coverage

Spawn the orchestrator agent for Phase 2 only. Pass the Phase 1 result as context (specifically: which test buckets passed, which fixtures already exist).

```
Agent tool with subagent_type "lt-dev:production-readiness-orchestrator":

  Phases: 2
  Base: <base-branch>
  Max iterations: <max-iterations>
  Project root: <pwd>

  Goal:
  Identify every flow (backend route / resolver, frontend page journey,
  cross-stack auth / file-upload). For each uncovered flow, write happy-path
  AND primary-error-path tests using the project's existing patterns.
  All newly added tests must pass before the phase exits.

  Return:
  - The Phase 2 report block
  - Coverage matrix with file:line references for added tests
```

### Phase 3 — k6 Load Test

```
Agent tool with subagent_type "lt-dev:production-readiness-orchestrator":

  Phases: 3
  Max iterations: <max-iterations>
  Max load VUs: <max-load-vus>
  Include soak: <include-soak>
  Project root: <pwd>

  Goal:
  Per the running-load-tests-with-k6 skill — install k6 if missing,
  start the API via managing-dev-servers (lt dev up preferred),
  scaffold tests/load/ if missing, run smoke then load (then soak if
  --include-soak). Walk the 9-step optimisation ladder until thresholds
  pass (p95<500ms, error rate<1%, checks>99% at the configured VU target)
  or iterations cap reached. Save baselines under tests/load/baselines/.
  Stop the API server before exiting unless the parent prefers to keep it.

  Return:
  - The canonical Load Test Report block
  - List of optimisation steps applied
  - Baseline regression delta if a prior baseline existed
```

### Phase 4 — Production Readiness Audit

```
Agent tool with subagent_type "lt-dev:production-readiness-orchestrator":

  Phases: 4
  Max iterations: <max-iterations>
  Project root: <pwd>

  Goal:
  Per the validating-production-readiness skill — walk all 9 pillars in order,
  classify findings as Critical / Major / Minor with file:line evidence,
  apply the auto-remediation table where possible, re-check after each fix.
  k6 results from Phase 3 feed Pillar 6 — read the report, do not re-run.
  Record the security check row of Pillar 4 and the rows "Backup of database and uploaded
  files" and "Restore tried" of Pillar 5 as `open (Phase 5)`. They are no finding here and
  count neither in the pillar verdict nor in this phase's global verdict.

  Return:
  - The canonical Production Readiness Report block
  - Per-pillar verdict and Auto-fixed counts
  - Blocking issues (Critical findings with file:line)
```

If global verdict is `NOT-READY`, **stop the workflow** and surface the report (the rows left open for Phase 5 alone never make it `NOT-READY`; Phase 5 closes them). The user must decide whether to re-run earlier phases after manual fixes.

### Phase 5 — `/lt-dev:review` Iterate-Until-Clean

This phase is orchestrated by the command directly because `/lt-dev:review` spawns its reviewers through the `Agent` tool, and lt-dev agents do not carry `Agent`, so a delegated review could not run its reviewers.

Loop with `iteration = 1`:

1. Invoke the `lt-dev:review` skill via the `Skill` tool with arguments `--base=<base-branch>`. Capture the resulting report.
2. Read the outcome from the sections `/lt-dev:review` actually writes (its Phase 5 report and Phase 6 closing block). It fixes every surviving finding itself, so there is no catalog to work through here:
   - the `**Ergebnis:**` line: "Keine Critical- oder High-Findings" or "N Findings behoben"
   - the `## Ergebnis` block of its Phase 6: what was fixed, whether `check` is green after the fixes, which findings were handed back to another session, and any open scope question
   - an unresolved blocker under "Check-Pipeline", and every line under "Nicht geprüft"
3. **If clean** (no Critical/High finding left open, `check` green after the fixes): record the result, carry the "Nicht geprüft" lines into the final report, and proceed to Phase 6.
4. **If not clean:** what stayed open is something the review could not fix on its own, and running it again on the same tree would only repeat it (a second `SOLVED` to the same peer, the same scope question). Resolve each open item once, then decide:
   - a scope question: ask the user once and apply the answer
   - a finding handed back to another session: wait for that session's `LANDED`, or record it as `needs-human`
   - a red `check` after the review's fixes: leave the loop and continue with Phase 6, whose loop owns it
   - anything else that only a human can settle: record it as `needs-human` in the final report
5. **Re-run from step 1 only when the tree changed since the last review** (an applied scope answer, a peer's fix that landed), so the review verifies the new state. Without a change, leave the loop with what step 4 recorded and continue with Phase 6. Increment `iteration` on every re-run; if `iteration > --max-iterations`, stop with verdict `STALLED` and surface the remaining blockers as needs-human in the consolidated report.

The expectation: one review that fixes what it can, one round of resolving what it left open, and a second review only on a changed tree.

If the `Skill` tool is not available in this runtime, fall back to spawning the same reviewers directly via `Agent` (mirror the parallel pattern from `/lt-dev:review` Phase 3A/3B). This is a degraded mode — record it in the final report.

**Security check of the go-live gate.** The review above covers the diff against `<base-branch>`. Afterwards run the security
check of [`go-live-gate.md`](${CLAUDE_PLUGIN_ROOT}/skills/validating-production-readiness/reference/go-live-gate.md)
in the scope its table gives: a first go-live audits the whole codebase, not the diff. Its result closes the open row of
Pillar 4, and an open Critical or High finding makes the global verdict `NOT-READY`.

**Infrastructure check of the go-live gate.** This run works locally and cannot see a backup by itself. Read the state of
the target system where this session has read access to the platform; ask the user once for the rest, in one question. The
answers close the two open rows of Pillar 5: a missing backup makes the global verdict `NOT-READY`, an untried restore
counts as Major. A production system without data yet follows the gate's "First go-live" rule: backup and restore tried on
a stage close both rows. Without access and without an answer the rows stay open, the final global verdict is at best `PARTIAL`,
and the report names them; `/lt-dev:git:ship` checks them again before the merge into production.

### Phase 6 — `pnpm run check` Iterate-Until-Green

```
Agent tool with subagent_type "lt-dev:production-readiness-orchestrator":

  Phases: 6
  Max iterations: <max-iterations>
  Project root: <pwd>

  Goal:
  Per the running-check-script skill — discover all check scripts,
  run per project, iterate the auto-fix loop until GREEN or STALLED.
  Apply the audit-finding fix escalation ladder for any audit failures.
  Honour the global --max-iterations as a circuit breaker.

  Return:
  - The skill's Step 8 report block
  - Per-project verdicts
```

If any project ends in `STALLED` with `Unresolved` blockers, **stop the workflow** and surface the report. The check script is the project's runnability oracle; an unrunnable project cannot ship.

### Phase 7 — Local CI Pipeline Validation

```
Agent tool with subagent_type "lt-dev:production-readiness-orchestrator":

  Phases: 7
  Max iterations: <max-iterations>
  CI format: <ci-format>
  Project root: <pwd>

  Goal:
  Per the validating-ci-pipelines-locally skill — detect pipeline format,
  ensure runner toolchain (gitlab-runner / act / docker-compose), parse jobs,
  resolve image+services+vars, execute each job in stage order. For failures,
  walk the remediation table; iterate. Save logs under tmp/ci-local/.
  Before returning, also when a job stays red, remove every container,
  compose project, volume and copy the run created (the skill's Step 9).

  Return:
  - The canonical Local CI Pipeline Report block, including its Left behind: line
  - Per-job table with verdict and iterations
  - Blocking jobs with root-cause analysis
```

A `Left behind:` entry the agent did not keep on purpose is an open item like any other: resume the agent to remove it before the workflow stops or moves on.

### Phase 8 — Browser Validation Walk

After all seven previous phases reached their terminal verdicts (Phase 1 green, Phase 2 coverage complete, Phase 3 thresholds passed, Phase 4 READY, Phase 5 clean, Phase 6 GREEN, Phase 7 PASS), run the final manual-style browser pass. This is the single phase the user actually walks alongside — the others are automated gates.

Follow the [`validating-changes-in-browser`](${CLAUDE_PLUGIN_ROOT}/skills/validating-changes-in-browser/SKILL.md) skill end-to-end:

1. The skill boots `lt dev up` (or fallback per `managing-dev-servers`).
2. It seeds `@test.com` accounts covering every role surfaced across Phase 4 (production-readiness audit), Phase 5 (security/backend/frontend review) permission matrices. Builds the account registry — every credential will appear in the final report.
3. It derives a step-by-step test list from the diff `<base>...HEAD` and walks it autonomously via Chrome DevTools MCP. Every step names its account explicitly.
4. Pre-existing issues found during the walk are fixed in the same loop (noted as also-fixed). Stall guard after 3 unsuccessful fix attempts.
5. The skill renders the walked list and closes with its own AskUserQuestion ship-or-optimize gate.

**Phase 8 verdict mapping for the final report:**

- Skill verdict `READY-TO-SHIP` → Phase 8 PASS.
- Skill verdict `OPTIMIZE` → Phase 8 FAIL. The user supplied scope notes. Loop back to Phase 1 with the new scope (counts as one iteration against `--max-iterations`).
- Skill verdict `WAITING-FOR-USER` → Phase 8 PENDING. Stop the workflow. The user will return with a verdict. The final report cannot be emitted yet.
- Skill verdict `CANCELLED` → Phase 8 ABORTED. Surface the skill's closing block. Do NOT emit `READY-FOR-PRODUCTION` global verdict.

If the skill returns `boot_failed` or `stall_guard_triggered`, the global verdict cannot be `READY-FOR-PRODUCTION` — surface the diagnosis and stop.

**Skip rule:** Phase 8 can only be bypassed via `--skip-step=8`. A skipped Phase 8 means the global verdict cannot be `READY-FOR-PRODUCTION` (the no-skip rule from the Behaviour Summary applies here too).

### Final Consolidated Report

Concatenate the Phase 1–8 reports (Phase 5 is the `lt-dev:review` executive summary, Phase 8 is the validating-changes-in-browser skill's final block), then emit:

```
# Production Readiness — Final Report

Project: <name>
Stack:   <backend|frontend|fullstack>
Base:    <branch>
HEAD start:  <sha>
HEAD end:    <sha>
Wallclock:   <total time>

| Phase | Verdict | Iterations | Auto-fixed | Needs-human | Skipped? |
|-------|---------|-------------|-------------|--------------|----------|
| 1. Full test suite              | … | … | … | … | no |
| 2. Flow coverage                | … | … | … | … | no |
| 3. k6 load (~<vus> VUs)         | … | … | … | … | no |
| 4. Production readiness         | … | — | … | … | no |
| 5. /lt-dev:review               | … | … | … | … | no |
| 6. pnpm run check               | … | … | … | … | no |
| 7. Local CI pipeline            | … | … | … | … | no |
| 8. Browser validation walk      | … | — | … | … | no |

Global verdict: <READY-FOR-PRODUCTION|NOT-READY|PARTIAL>

Critical blockers (must fix before production):
- <phase> / <pillar or job> / <file:line> — <one-line description>

Needs-human residuals (review and decide):
- <phase> / <pillar or job> / <file:line> — <one-line description>

Recommended next commands:
- /lt-dev:check                            # quick re-validation after fixes
- /lt-dev:review --base=<branch>           # re-run review only
- /lt-dev:production-ready --phase=<N>     # re-run a single phase
```

Then the gate's evidence block, for the release MR/PR. Phases 5 to 8 may have changed code and packages after the checks,
so first repeat the security check for `<checked commit>..HEAD`, and the performance check when that range touches the
frontend, its packages or its build. `Stand` names the commit checked last, on a clean tree; uncommitted fixes are committed
first (ask) or the block waits. No block when Phase 4 or 5 was skipped or did not finish.

After printing the report, use `AskUserQuestion` to ask the user whether to:

1. **Address remaining blockers now** — agent applies fixes for the listed needs-human items where feasible
2. **Open tracking tickets** — for each blocker, draft a Linear issue (do not create until user confirms)
3. **Stop here** — user reviews the report and acts manually

This mirrors the closing pattern of `/lt-dev:review`.

---

## Behaviour Summary

- **Strict order**: Phase 1 → 2 → 3 → 4 → 5 → 6 → 7. Skipping the order is not supported (use `--phase=N` to re-run a single phase after a fix).
- **Strict no-skip**: every test skip is a blocker. Convert or escalate, never accept.
- **Hard stops**: Phase 1 FAIL, Phase 4 NOT-READY, Phase 6 STALLED, Phase 7 FAIL → workflow stops, report surfaced, no Phase 5/later runs.
- **Configurable iteration cap**: `--max-iterations` (default 5) applies to every iterate-until-green loop.
- **Long-running tasks**: k6 soak and CI compose runs use `run_in_background: true` inside the agent; the agent polls or waits for the summary file; before it returns, also on a hard stop, it removes the servers, containers, volumes and copies it created and nothing else (its Cleanup rule; the `managing-dev-servers` skill, section Docker resources, worktrees and clones).
- **No silent skips**: phases bypassed via `--skip-step` are listed as `Skipped? yes` in the final report and the global verdict cannot be `READY-FOR-PRODUCTION` without all 7 phases passing.

## Limitations

- Phase 5 requires the `Skill` tool. If the runtime forbids it, the command falls back to direct Agent spawning of the reviewer set — this is a degraded mode and is recorded in the final report.
- Phase 7 depends on Docker. On machines without Docker, the agent classifies the phase as `BLOCKED — runner toolchain unavailable` and the global verdict cannot be `READY-FOR-PRODUCTION`.
- This command does not deploy. It only proves the project is ready to be deployed.
