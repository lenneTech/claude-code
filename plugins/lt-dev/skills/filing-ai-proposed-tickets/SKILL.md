---
name: filing-ai-proposed-tickets
description: 'Governs every Linear ticket Claude opens for work nobody asked for (duplicate search, Triage state, AI label, per-run cap); triggers on "Folge-Ticket".'
user-invocable: false
---

# Filing AI-Proposed Tickets

A ticket Claude opens on its own initiative is a different object from a ticket a person wrote. It
carries a machine's judgement about what matters, it arrives in a backlog the machine does not have
to work through, and it competes for attention with work somebody actually committed to. So it is
filed differently: it lands in **Triage**, it is **labelled** as an AI proposal, and it is filed
**only after** checking that the same idea is not already sitting in the backlog.

## When this applies

Any ticket whose origin is Claude rather than the user, and only after Part 0's first check found that the running
task cannot fix it:

- an improvement, refactor, or feature idea noticed while doing something else
- an improvement idea from `/lt-dev:review` or the browser walk that is real but outside the current ticket
- a root cause in code this work cannot change (a third-party dependency, another team's service)
- a follow-up that a deliberate scope cut left behind

**A defect found while working a ticket is never filed.** It is fixed in that ticket, pre-existing or not, coordinated with parallel sessions through the ledger (`take-ticket` STEP 6c). It surfaced there, the context to fix it is loaded there, and a ticket for it would be picked up by someone who has to rebuild that context first. A cause that lives in a base repo is fixed in the base repo, not filed.

It does **not** apply to tickets the user asked for. Those go through `/lt-dev:create-story`,
`/lt-dev:create-task`, or `/lt-dev:create-bug` and land in the normal workflow with no AI marking:
a human decided they should exist, which is exactly the signal Triage and the label are there to
supply for everything else. Those commands run the same search as Part 1 before they create
anything, but on a match the user decides whether to extend, link or create anyway.

## Part 0 — The gate: does this deserve a ticket at all?

Ask before anything else, because the failure mode here is not a badly filed ticket, it is a
hundred well-filed ones. One task that spawns a dozen follow-ups has not helped anybody; it has
moved the work into a backlog and added the cost of triaging it.

**First check: can the running task fix it? Then fix it there, and file nothing.** A finding gets a ticket only
when fixing it in this run needs one of three things:

- **Access this run does not have:** another team's service, a third-party dependency, a system or a credential
  the session cannot reach.
- **A decision only the user can make:** a product or scope choice, or a contract or data-model change nobody
  decided. Ask now when the user can answer in this run; a ticket only when the answer cannot come here.
- **Clearly more effort than the task itself:** a redesign or a codebase-wide refactor next to a small ticket.

Being independent of the task, or workable in parallel, is not one of them: the context to fix it is loaded now,
while a ticket costs a triage decision, a pick and a context rebuild before anyone starts. A finding worth acting on
that none of the three covers is fixed in the task that found it. Worth acting on means a demonstrated defect, cost or
missing capability. Work with no concrete benefit (a dependency upgrade that fixes nothing, rework this task does not
need, a review finding below the bar, a walk idea nobody would miss) is neither fixed nor filed: it is dropped, or stays a line in the caller's
summary, where the user decides. Decided by Kai, 2026-11-07, because new tickets kept arriving faster than the team
worked them off.

When one of the three applies, file a proposal only when all three of these hold as well:

- **It is demonstrated, not suspected.** You can name the concrete failure, the concrete cost, or
  the concrete missing capability. "Könnte man schöner machen" is not a ticket.
- **It survives outside this conversation.** Somebody reading only the ticket, weeks later, can
  tell what it is for.
- **Doing it later is genuinely worse than never doing it.** If nobody would miss it, dropping it
  is the honest outcome.

**A finding a review deliberately dropped does not become a ticket.** Below the severity floor
means it was judged not worth acting on — turning it into a ticket reverses that judgement by the
back door and re-creates exactly the pile the floor exists to prevent. Dropped is dropped.

**Cap: at most three proposal tickets per run.** More than three means the run found a theme, not a
list. File one ticket that names the theme and lists the instances in its body. If a fourth
genuinely independent proposal turns up, that is a signal to ask the user rather than to keep filing.

**Never re-file something the user declined in this session.**

## Part 1 — Search for an existing ticket first

The backlog usually already knows. Filing a near-duplicate costs somebody a merge decision and
splits the discussion across two tickets.

**1. Derive three to five distinct search phrases** — not variations of your proposed title. Cover
the affected surface (`Rechnungsübersicht`), the symptom (`Sortierung falsch`), and the mechanism
(`Pagination`). A single phrase finds a single ticket.

**2. Run the searches:**

```
SearchEntities
  entityType:   "Issue"
  queries:      ["<phrase 1>", "<phrase 2>", …]        # all phrases in one call, one to five words each
  selectByType: { Issue: { identifier: true, title: true, status: true, labels: true, team: true, url: true } }
```

With the `snake_case` family it is one `list_issues` per phrase: `team`, `query`, `limit: 10`,
`fields: ["id", "title", "status", "labels", "url"]` ([calls](../writing-linear-comments/reference/linear-tools.md)).

Plus one pass over the team's existing AI proposals, which are where a previous run would have put
the same idea:

```
ListIssues   view: { type: "Team", teamId, facet: "all" }   filter: { labels: { $any: ["<the AI label>"] } }   limit: 50
```

**3. Read the candidates before judging them.** Linear's search is loose: it
returns related tickets, also from other teams, and a plausible-looking title is not evidence. Open each
candidate and decide against its actual content.

**4. Act on the outcome:**

| Outcome | Action |
|---------|--------|
| A ticket already covers the same need | **Do not create anything.** Add what is new as a comment on that ticket (per [`writing-linear-comments`](../writing-linear-comments/SKILL.md)), or sharpen its description via `UpdateIssue` with a `patch` operation. Report which ticket you extended. |
| A ticket covers part of it | Extend that one with the overlapping part; file the genuinely new remainder as its own proposal and link the two as related. |
| A ticket covers it but was closed as "Won't Do" / "Won't Fix" | **Do not re-file.** Somebody already decided. Say so in the report instead. |
| Nothing matches | File the proposal per Part 2. |

State the search outcome in the report either way — "kein passendes Ticket gefunden (5 Suchen)" is
information, and it is what makes the duplicate check checkable rather than claimed.

## Part 2 — File it

**1. Resolve the Triage state.** Triage is where a human decides whether a proposal becomes work.
That decision is the point of the whole routing, so a proposal never lands in a working state.

```
RetrieveEntities   entities: [{ type: "Team", id: "<team key>" }]   selectByType: { Team: { issueStates: true } }
```

- An entry with `stateType: "triage"` exists → create the issue with `state: { type: "triage" }` (`save_issue`:
  `state: "triage"`). The type resolves directly; you do not need the state id.
- No triage state (the team has Triage disabled) → use the **unstarted** state, usually `Open`, and
  say in one line that the team has no Triage so the ticket landed in `Open` instead. **Never
  `Backlog`**: the auto-pick pool of `take-ticket` and `ticket-cycle` excludes it, so a backlog
  ticket is one nobody will ever pick up again.

**2. Resolve the AI label.** Read the team's labels and take the first case-insensitive match from:
`KI-Vorschlag`, `KI-Idee`, `KI`, `AI-Suggestion`, `AI Suggestion`, `ai-suggested`, `AI`, `Claude`.

```
ListIssueLabels   view: { type: "Team", team: { key: "<team key>" } }   limit: 50   # page.hasMore: continue with skip
```

No match → create the default once, scoped to the team, and mention it in one line so the user
knows a new label now exists in their workspace:

```
CreateIssueLabel
  name:        "KI-Vorschlag"
  color:       "#8B5CF6"
  description: "Von Claude Code automatisch vorgeschlagenes Ticket — vor der Umsetzung fachlich prüfen"
  team:        { key: "<team key>" }
```

A team that prefers a different name creates a label with any of the recognised names once; every
later run finds it and uses it.

**3. Create the ticket** with `CreateIssue`: `team`, `title`, `description` (Part 3), `state` from
step 1, `labels` including the AI label, and `relationships: [{ isRelatedTo: <UUID> }]` where a related ticket was found. Leave it
**unassigned** — assigning a machine's proposal to a person hands them work they never accepted.
Set no priority; priority is the triaging human's call.

**4. Report it** in one line per ticket: identifier, title, state, and what the duplicate search
found.

## Part 3 — What the ticket says

The reader is a person deciding in Triage whether this is worth doing. They need the evidence, not
the enthusiasm.

```markdown
> Vorschlag von Claude Code — nicht beauftragt. Bitte in Triage fachlich prüfen.

## Vorschlag

<one or two sentences: what should change, in the language of the person who would benefit>

## Beleg

<what was actually observed, with file:line, log excerpt, or reproduction steps. This is the part
that makes the proposal checkable — without it the ticket is an opinion.>

## Auslöser

Aufgefallen bei <Ticket-ID / Aufgabe>. <One sentence on why it was out of scope there.>

## Nutzen und Kosten

<what improves, and a rough size. "Unklar" is an acceptable answer; a made-up estimate is not.>
```

Rules for the body:

- **The evidence section is mandatory.** A proposal without it does not clear Part 0's first
  condition and should not have reached this point.
- **Name the origin ticket.** Triage needs to know which piece of work turned this up.
- **No severity labels, no scores, no percentages** carried over from a review report. They mean
  nothing outside the report they came from.
- **German for lenne.tech workspaces**, matching the surrounding tickets.
- Run the prose through [`unslop`](../unslop/SKILL.md) before posting.

## Hard Rules

- **Fix first.** A finding worth acting on that the running task can fix is fixed there. A ticket only when the fix
  needs access this run does not have, a decision only the user can make, or clearly more effort than the task itself.
  Small leftovers go into the same MR/PR together, not into a ticket each.
  Work with no concrete benefit is neither fixed nor filed.
- **Search before filing, and report what the search found.**
- **Triage, or the unstarted state when the team has no Triage. Never Backlog.**
- **Always labelled.** An unlabelled AI ticket is indistinguishable from a commitment somebody made.
- **Unassigned, no priority.**
- **At most three per run**, and never more than one per distinct theme.
- **A dropped review finding stays dropped.** It does not reappear as a ticket.
- **Never a proposal for work the user explicitly asked for** — that is a normal ticket.

## Related Skills

- [`writing-linear-comments`](../writing-linear-comments/SKILL.md) — the comment format used when extending an existing ticket instead of filing a new one
- [`unslop`](../unslop/SKILL.md) — the prose pass every ticket body gets
- [`coordinating-peer-sessions`](../coordinating-peer-sessions/SKILL.md) — before filing against code another session is mid-change on, ask its author instead
