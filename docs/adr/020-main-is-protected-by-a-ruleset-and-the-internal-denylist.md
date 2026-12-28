# ADR-020: `main` is protected by a ruleset, and the internal denylist is checked server-side inside lenne.Tech, never as a GitHub secret

**Date:** 2026-11-26 · **Status:** accepted · **Topic:** Security
**Supersedes:** [ADR-013](013-secrets-and-client-data-are-kept-out-of-the-public.md) in part (its consequence that the denylist check runs only locally)

## Context

ADR-013 runs the scanner at three layers, and the check against the internal denylist only where the private list is
available. A contributor's machine without the list, or without the hooks, therefore relied on review alone, and `main`
had no branch protection. The protection has to hold without depending on the setup of a single machine.

## Decision

- **Ruleset on `main`:** changes reach `main` through a pull request with green required checks, merged as a squash; force
  pushes and deleting `main` are blocked. The release script (ADR-018) keeps writing the version bump.
- **The denylist check runs server-side inside lenne.Tech** and reports a commit status (`lenne.Tech internal denylist`) with
  the number of findings, file and line. It runs no code from this repository. A denylist hit is fixed by removing the
  value (ADR-013), never by an exception here; a genuine false positive is corrected in the private repository.
- **Hosts and addresses a workflow needs come from secrets, never from Actions variables or the file.** Workflow logs are
  public here, and only secrets are masked. A secret holds the host alone, because an error message can name the host
  without the rest of the URL (`.github/workflows/docs-rebuild.yml`).

## Rationale

- The maintainer decided on 2026-11-26 to keep the denylist out of GitHub entirely, also as a secret.
- A required check only blocks a merge, so it needs a pull request requirement.
- A squash brings only the checked state to `main`, not the intermediate commits.
- Running only its own script and ignoring exceptions from the checked commit keeps the check independent of the change
  it judges.

## Rejected alternatives

- **The denylist as a GitHub secret read by the CI guard**: see Rationale.
- **An approving review as the gate**: a review does not reliably notice an internal value, while a required check does.
- **An entry in `.secrets-allow` for a denylist hit**: it would publish the value permanently (ADR-013).

## Consequences

- A red check blocks the merge; a pull request waits until the server-side check has reported.
- A pull request from a fork is merged after a maintainer has pushed its branch into this repository.
- Operation, schedule and access of the server-side job are documented in the private repository.
- ADR-013 stays in force for the scanner and its three layers.

## Evidence

- Ruleset and server-side job introduced 2026-11-26; the job and its documentation are in the private repository
- `scripts/scan-secrets.sh` (prints file and line only); `.githooks/pre-push`; `scripts/bump-version.ts`
