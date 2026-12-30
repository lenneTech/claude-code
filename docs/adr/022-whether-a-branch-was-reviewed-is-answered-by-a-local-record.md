# ADR-022: Whether a branch was reviewed is answered by a local record of the reviewed content, and nothing lands without one

**Date:** 2026-12-30 · **Status:** accepted · **Topic:** Plugin architecture

## Context

`/lt-dev:review` was optional: `ticket-cycle` asked for it and recommended "no" for small tickets, and `git:ship`
required it only for hotfixes. The maintainer decided on 2026-12-30 that it belongs to every ticket with code. A gate
before the merge then needs an answer to "was this branch reviewed?", and the commit SHA cannot give it: the review runs
before its fixes are committed, and `git:ship` rebases every branch.

## Decision

- The review runs for every ticket with code, without a question. Only the user's `--no-review` skips it, and the
  exception is named in the MR/PR.
- `/lt-dev:review` records the content it covered with `scripts/review-record.mjs`, once no Critical or High finding is
  open. `git:ship` checks the record after the commit (STEP 2.5) and again right before the merge.
- A file is covered when recorded steps lead from its version in the base to its version in the branch, or, on a base
  that moved, when its diff including context is the recorded one. Everything else is uncovered and gets reviewed, and so
  is a branch that has lost a reviewed file since, a guard for example.
- Records stay in the clone (`<git dir>/lt-dev/reviews/`) and are never committed.

## Rationale

- Small changes are included because one changed line can open a route.
- Content survives commit, amend, squash and rebase, so a covered branch is not reviewed twice, and a change after the
  review is found by itself.
- When in doubt the script says "not covered". The price of a wrong answer is then a second review, never a gap.

## Rejected alternatives

- **The reviewed commit SHA:** lost with the first rebase, and wrong as soon as the fixes are committed.
- **A line in the MR/PR or a comment as proof:** anybody who can write there can write it.
- **A git note or a committed file:** changes the branch or the remote for something only this clone needs.
- **Asking the session whether it reviewed:** lost after `/clear`, and in another session never known.

## Consequences

- On another machine there is no record. `git:ship` asks then, and records what the developer states was reviewed; an
  unattended run reviews again.
- A review against `main` covers shipping into `dev` only for files both have in the same version. For the others the
  reviewed diff would not show a change of `dev` the branch undoes, so they are reviewed again.
- The record is a memory aid on the developer's own machine, not a signature.
- Fixes from the browser walk, a rebase conflict or a CI run come after the review, so they are reviewed on their own.
- A small ticket takes longer than before: at least one reviewer, and two builds when it can change a public page.

## Evidence

- `plugins/lt-dev/scripts/review-record.mjs` and its tests: commit after the review, later change, rebase, moved line,
  binary file, excluded path
- `plugins/lt-dev/commands/git/ship.md` STEP 2.5 and STEP 8, `commands/ticket-cycle.md` STEP 2 and STEP 3,
  `commands/review.md` Phase 6
