# Linear MCP Tools: Which Call for Which Step

The Linear MCP server exists in two tool families. Which one a session has depends on the workspace, so look at the
tool names the session offers and use that column. The families never mix within a session. Every name below carries
the prefix `mcp__plugin_lt-dev_linear__`.

lt-dev commands and agents grant both families by exact name. A step that names a `PascalCase` tool means the operation
in this table; with the `snake_case` family use the call on the right.

| Operation | `PascalCase` family | `snake_case` family |
|---|---|---|
| Read a ticket | `RetrieveEntities` `entities: [{type: "Issue", id: "ABC-123"}]` plus `selectByType` (below) | `get_issue` `id` |
| Read its comments | same call, field `comments` | `list_comments` `issueId` |
| List tickets | `ListIssues` `view`, `filter`, `select`, `limit` (at most 50), `skip` | `list_issues` `team`, `project`, `state`, `assignee`, `label`, `fields`, `limit` |
| Search tickets by phrase | `SearchEntities` `entityType: "Issue"`, `queries: ["…"]` | `list_issues` `team`, `query`, `fields` |
| Create a ticket | `CreateIssue` | `save_issue` without `id` |
| Change a ticket | `UpdateIssue` `issue: {id: <UUID>}` | `save_issue` with `id` |
| Sub-issues and relations of a ticket | fields `parentIssue`, `subIssues`, `relations` | `list_issues` `parentId`; `get_issue` `includeRelations: true` |
| Link tickets | `relationships` (`CreateIssue`) or `issueRelations` (`UpdateIssue`): `[{isRelatedTo: <UUID>}]`, `[{isBlockedBy: <UUID>}]` | `save_issue` `relatedTo`, `blockedBy` |
| Post a comment | `PostComment` `body`, `target: {type: "Issue", id: <UUID>}` | `save_comment` `issueId`, `body` |
| Reply to a comment | `PostComment` `target: {type: "Comment", id: <UUID>}` | `save_comment` `parentId`, `body` |
| Edit a comment | `EditComment` `comment: {id: <UUID>}`, `body` | `save_comment` `id`, `body` |
| Documents of a ticket | field `documents` of the ticket, or `ListDocuments` `parent: {type: "Issue", id: "ABC-123"}` | `get_issue` → `documents`, or `list_documents` |
| Read a document | `RetrieveEntities` `type: "Document"`, field `body` | `get_document` `id` → `content` |
| Attach a document | `CreateDocument` `title`, `content`, `parent: {type: "Issue", id: "ABC-123"}` | `save_document` `issue`, `title`, `content` |
| Update a document | `UpdateDocument` `document: {id: <UUID>}`, `content: [{type: "replace" \| "patch", value}]` | `save_document` `id` plus `content` or `patch` |
| Workflow states of a team | `RetrieveEntities` `type: "Team"`, field `issueStates` (`name`, `stateType`) | `list_issue_statuses` `team` |
| Labels of a team | `ListIssueLabels` `view: {type: "Team", team: {key}}`, at most 50 per call; `name` finds one label, ignoring case | `list_issue_labels` `team` |
| Create a label | `CreateIssueLabel` `name`, `team`, `color` | `save_issue_label` |
| Teams, projects, people | `ListTeams`, `ListProjects` (by name: `SearchEntities` `entityType: "Project"`), `ListUsers` | `list_teams`, `list_projects`, `list_users` |
| The signed-in user | `GetCurrentUser` | `get_user` `me` |
| Read an uploaded file | `ReadFile` `assetUrl` | `get_attachment` |
| Look at images in a text | `ExtractImages` `markdown` | `extract_images` |
| Upload a file | `PrepareFileUpload`, `PUT`, then `CreateAttachmentFromUpload` for an attachment | `prepare_file_upload` or `prepare_attachment_upload`, `PUT`, then `create_attachment_from_upload` |

## Read a ticket completely

Without `selectByType`, `RetrieveEntities` returns summary fields only: no description, no comments, no documents. A
run that skips the selection builds from the title. Ask for what the step needs; for an implementation or a review that
is:

```
RetrieveEntities
  entities:     [{ type: "Issue", id: "ABC-123" }]
  selectByType: { Issue: { identifier: true, title: true, url: true, description: true, status: true,
                           statusType: true, priority: true, assignee: true, team: true, project: true,
                           labels: true, parentIssue: true, subIssues: true, relations: true,
                           comments: true, documents: true, attachments: true } }
```

- Long lists come in windows: `{ page: { hasMore, totalCount … }, items }`. Fetch the rest with
  `comments: { offset, limit }` while `hasMore` is true.
- Field names are strict, a guessed one fails the call. `DescribeEntityTypes` `types: ["Issue"]` lists them.
- At most ten entities per call, so several tickets fit into one.

## Writing takes UUIDs

`UpdateIssue`, `PostComment`, `EditComment` and `UpdateDocument` accept only UUIDs. The identifier (`ABC-123`) works for
reading and as the parent of a document. `RetrieveEntities` returns the UUID in `id`; keep it next to the identifier.

```
UpdateIssue
  issue:    { id: "<issue UUID>" }
  state:    { name: "Dev Review" }             # exactly as the team spells it
  assignee: { id: "<user UUID>" }              # or null to unassign
  labels:   [{ type: "add", labels: [{ name: "Bug" }] }]
```

With `save_issue` the parameters are `assignee` and `state` (a name, an ID, for the assignee also `"me"`), never
`assigneeId` or `stateId`: those are rejected and nothing is written.

Both families unassign with JSON `null`. An empty string is no way to unassign.

## Filtering a list

```
ListIssues
  view:   { type: "Team", teamId: "<team UUID>", facet: "all" }     # or { type: "Project", projectId }
  filter: { status: { $is: ["Open", "Fix Needed"] }, assignee: { $is: ["current", "missing"] } }
  select: { identifier: true, title: true, status: true, priority: true, assignee: true, labels: true,
            createdAt: true, url: true }
  limit:  50
```

- **Status names are matched exactly, upper and lower case included.** `Fix needed` against a state called `Fix Needed`
  returns an empty list without an error (measured 2026-12-30), which reads as "no tickets". Take the names from the
  team's `issueStates` first and pass them on unchanged.
- `current` is the signed-in user, `missing` means unassigned. `labels` takes `$any`.
- `page.hasMore` tells whether more follow; continue with `skip`.

## Searching

Search matches by meaning or loosely by title, in both families. A hit is a candidate, never proof: open it and decide
against its content. Give `SearchEntities` up to five phrases of one to five words in one call. For tickets it searches
the whole workspace (`teamIds` narrows only name searches such as labels and users), so check the team of each hit.
Archived tickets are left out unless `includeArchived` is set.

## Limits

- **Delete tools exist in the `PascalCase` family; lt-dev grants none of them.** Removing a ticket, comment or document
  is the user's decision and happens in Linear.
- **`CreateIssueLabel` is meant for explicit requests.** The one label lt-dev creates on its own is the AI label in
  [`filing-ai-proposed-tickets`](../../filing-ai-proposed-tickets/SKILL.md).
