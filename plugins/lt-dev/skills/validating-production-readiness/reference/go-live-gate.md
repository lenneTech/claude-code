# Go-Live Gate: Security, Performance and Infrastructure Before Every Production Release

Nothing goes live without a security check and a performance check of exactly the state that goes live, and without an
infrastructure check of the system that takes it.

> Why on top of the reviews per change: such a review sees neither what was there before the change nor what only arises
> where two changes meet. Lighthouse measures the first load of a page, while visitors move through the site. And neither
> tells whether the data can be brought back when the release goes wrong.

## When it applies

Every change of a production branch (`main`, `master`, `productive`) or production lane that visitors or customers use.
A repository that deploys nothing from that branch (a library, a template, a plugin) is not covered: its release has
its own gates. An API without a frontend runs the security check and the infrastructure check.

| Release | Scope |
|---|---|
| First go-live, relaunch, major framework update, or no earlier release MR/PR carries the [evidence block](#evidence-block) | **Full:** the whole codebase and every public page type |
| Every other release to production | **Delta:** security over everything since the commit in the last evidence block, hotfixes included, **plus every item under „Nicht geprüft“ and every open finding of that block**, carried over until checked or fixed; packages and images in full; performance against the values in that block; infrastructure: the delta rows of its [table](#infrastructure-check) |
| Urgent hotfix (hotfix mode of `/lt-dev:git:ship`) | Its own review is enough to ship. It gets no evidence block, so the next promotion covers it |
| Rollback to a state that was live before | None, it does not wait |

**Where a delta starts:** at the block of a **merged** release MR/PR whose commit is part of the production branch
(`git merge-base --is-ancestor <commit> origin/<production branch>`) and whose security check ran. After a squash merge the
checked commit is not part of it; the merge commit of that MR/PR is the start then. Anything else, a
block in an open or unmerged request included, is no start: go further back, or check in full.

**Result:** a Critical or High security finding, a missing backup (no current successful run, or data it leaves out; a
system without data follows [First go-live](#first-go-live)), or public HTML, JS or CSS delivered uncompressed, stops the
release until it is fixed. Only the user can release anyway; the evidence block then counts it as open, with their decision. A worse performance value and every other infrastructure gap
are shown to the user with cause and effect, and they decide. An unattended run stops before the merge in all these
cases. An infrastructure gap the user accepted before stays listed in every block and stops a later run only when it grew
or when it is a missing backup. "Not checked" never reads as passed.

## Security check

**Safe targets.** Attacks, load, crafted uploads and every writing request run only against a local production build with
throwaway data, in a container started with the stage's memory limit (`docker run --memory=<limit>`). A deployed stage or
production gets single reading requests only, for the (live) rows. Every reviewer prompt carries these two sentences.

1. **Independent reviewers per area.** Spawn `lt-dev:security-reviewer` over the range (full scope: one each for backend,
   frontend and infrastructure, told to audit the existing code instead of a diff). Every finding needs its place in the
   code and a reproduced attack. Every container and process a reviewer starts carries a name with a prefix you give it,
   so that you can clean up after it.
   **A reviewer can break off** because the model declines to reproduce attacks, which shows as an API error. Do not
   work around it by rewording the order. Have the protections of that area checked by reading the code instead, list the
   attacks that were not run under „Nicht geprüft“, and let the user decide about the release; an unattended run stops
   before the merge. Then stop and remove what the reviewer left running, by its prefix only.
2. **Verify each finding yourself** before it counts; a good part does not hold. "Not affected" is said only when the
   test that reproduces the attack is green on this code.
3. **Packages and runtime, on every long-lived branch:** `pnpm audit`,
   `node "<plugin root>/scripts/check-runtime-images.mjs" --dir <repo root> --branches` (`<plugin root>`: three
   directories above the one this file is in). `pnpm audit` sees neither the libraries inside the `node` binary nor the
   packages of a vendored core; compare that core with the current upstream version separately.
4. **Check what is delivered, not only the code:** the points marked (live) below, on the stage that serves the same
   state.
5. **Two lists for the fixes:** without a visible effect, fix directly; visible to users, collect and have the user
   approve. A fix can open a gap of its own, so it is reviewed like any change.

What a full check covers. A green `check` answers none of it:

| Area | Check |
|---|---|
| Permissions | A permission matrix as a test that has to contain EVERY route. Who may assign roles (raising oneself)? Who may delete accounts of higher roles or change their e-mail (account takeover)? Lists filter and sort only by released fields, otherwise the filter reads out blocked ones |
| Accounts and sessions | A password reset ends all sessions; reset tokens are stored as a hash; a new e-mail address counts after confirmation; the account status is named only after the right password; privileged accounts have an idle limit; password rules hold on the server |
| Abuse behind the proxy | `trustProxy` equals the exact number of hops, otherwise the rate limit counts all visitors as one or a header bypasses it. Public forms have a limit per client, per address and in total |
| Answers (live) | Security headers and CSP on the real answer; no version numbers besides the build identity endpoints (`/meta`, `/health-check`), which the deploy checks need; GraphQL playground and helper routes off; no development tools in the production bundle; no personal data in public API answers, also where the page does not show it |
| Logs (live) | No tokens or credentials, start log included; no e-mail addresses (SMTP errors contain them) |
| Uploads and downloads | Size, allowed types AND file content checked on the server; method override headers cannot bypass the login |
| Memory | In the container with its real memory limit: many slow downloads of one large file, crafted images (interlaced 16-bit PNG, huge colour profiles), aborted downloads (open files and cursors) |
| Secrets | No passwords of test accounts in migrations; no test accounts on production; the minimum strength of secrets is enforced on every stage |
| Scheduled jobs | Jobs with an effect outside the system (payments, mails, deadlines) skip deleted and incomplete records; every job has a check for its backlog, so a silent failure is noticed |
| Audit trail | Changes to accounts and access to sensitive documents are logged, with field names and without values |
| Outside systems | Rights at payment provider, object storage, repository and CI variables; SPF, DKIM and DMARC; old domains and deploy tokens |

A delta check covers the areas the range touches, plus packages, runtime and the two (live) rows.

## Performance check

Rules and commands: `developing-lt-frontend` → `reference/performance.md`.

1. **Delivery:** `check-page-speed.mjs <url>...` against the stage that serves this state. A stage behind a login
   answers 401: use a local production build there, and repeat the check on production right after the release.
2. **Every public page type**, not only the start page, with real content: editors' images and texts cause findings that
   test data does not show. The delta check may leave out page types the range cannot affect, and names them.
3. **Lighthouse with the script's pinned version**, median of three runs, mobile and desktop:
   `check-page-speed.mjs <url>... --lighthouse`. Another version scores differently, so compare only values of the same
   one. Without earlier values the limits are mobile 90, desktop 95, accessibility 100; afterwards the values of the
   last evidence block. More than 5 points or 10 % KB worse needs a cause.
4. **Layout shifts on page changes.** Lighthouse measures only the first load. The project has the E2E test from
   `performance.md` → "Layout shifts on page changes", and it is green; a full check adds it where it is missing.
5. **Images and compression are attack surface too** (memory, BREACH): when the range touches them, the security check
   covers them.

## Infrastructure check

**Read only on live systems:** backup lists, job results, metrics, configuration. A restore, a crash, a full disk and a
rollback are tried on a stage or on a throwaway system, never on production. A restored backup holds real personal data:
its system is reachable only for the people who test it, sends no mail and is deleted afterwards. Someone without access
to the platform asks the person who has it, and names what they confirmed and when.

| Point | Full | Delta |
|---|---|---|
| Agreed limits | The user has named the longest acceptable downtime and the largest acceptable data loss; the backup interval and the restore time fit them | Unchanged, or agreed anew |
| Backup | Database **and** uploaded files, stored apart from the live system, so that losing the server or its account does not lose both | A successful run from right before the release; every database and storage location the range adds is included |
| Restore | Restored once into an empty system, the app started on it, data and files opened, the time taken noted | Repeated when the way of backing up or the storage changed |
| Database change | Every migration tried on a copy with realistic data, its way back too; a one-way migration is named as such and has the backup as its way back | Same, for the migrations in the range |
| Restart and update | The service comes back by itself after a crash and after a reboot of the server; an update runs without interruption, or the interruption is agreed | For added services and jobs |
| Reserve | Memory, CPU and disk at peak load leave room, and the disk also for the growth until the next look; limits are set per container | Still enough with what the range adds |
| Way back | The previous version is running again within 5 minutes, tried once | The previous image is still in the registry and fits the migrated database |
| Alerts | Outage, error rate, full disk, failed or missing backup: each reaches a named person, proven with a test alert | For added services and jobs |
| Domain and certificate | Both renew by themselves, with an alert before they expire; the owner of the domain is known | For added domains |

### First go-live

A production system that does not exist yet, or holds no data yet, cannot have a successful backup. For it the check is
split; a relaunch that takes over existing data follows the table unchanged.

- **Before the merge:** schedule and separate storage are decided, and backup and restore were tried once on a stage with
  the same setup. Without that the backup counts as missing. "Way back" does not apply: there is no previous version.
- **Right after the deploy, before visitors or real data:** create the backup schedule on production, start the first run
  and confirm that it succeeded and covers database and files. Until then the go-live is not finished, and the evidence
  block says „Erste Sicherung steht aus“; add the result afterwards.

A backup nobody has restored counts as unproven and goes under „Nicht geprüft“. The rows match pillars 3 and 5 to 8 of
[SKILL.md](../SKILL.md); when the full audit ran on the same state, take its results over instead of checking twice.

## A green run is not yet a result

- A test run in which every test was skipped is red, whatever its exit code says. Read the number of passed tests.
- A regression test counts once it was red without the fix.
- Tests against GridFS say nothing about S3: run the storage path of production at least once locally against an S3
  container.

## Evidence block

Goes into the release MR/PR description, in German, before the merge:

```markdown
## Go-Live-Prüfung

- Stand: `<commit>` · <YYYY-MM-DD> · Umfang: voll / seit `<commit der letzten Prüfung>`
- Sicherheit: <n> Befunde, <n> behoben, <n> offen (<Entscheidung und von wem>)
- Pakete und Laufzeit: <Ergebnis von audit und check-runtime-images>
- Performance (Lighthouse <Version>, Median aus 3):

| Seite | Mobil vorher → jetzt | Desktop vorher → jetzt | Barrierefreiheit | KB vorher → jetzt |
|---|---|---|---|---|

- Layout-Sprünge beim Seitenwechsel: <Test grün / fehlt>
- Infrastruktur: <Sicherung vom <YYYY-MM-DD HH:MM>, Rückspielung geprüft am <YYYY-MM-DD>, Rückweg, Reserve, Alarme; Lücken mit Entscheidung und von wem>
- Nicht geprüft: <was und warum, oder „nichts“>
```

- **No attack details and no infrastructure details where outsiders can read.** The block gives counts and results there,
  no hosts, paths or storage names; an open finding or gap is described where only the team reads it.
- **It holds for its commit, checked on a clean tree.** When the source branch moves before the merge, check the added
  commits and update the block.
- **Text in a description is no proof.** Whoever can edit it can write a block. A run relies only on one it wrote itself
  or the user confirms.

## Right after the release

The commit in the health or meta endpoint is the released one, no restarts, memory steady, no new error lines, the real
pages load. On a [first go-live](#first-go-live), run and confirm the first backup before visitors come. Then repeat the delivery check on production, and run PageSpeed Insights where the pages are public. Its score
varies between runs: hold a drop against a local measurement of the same state before calling it a regression. Real
visitor data (Core Web Vitals) covers 28 days, so it still contains old visits.
