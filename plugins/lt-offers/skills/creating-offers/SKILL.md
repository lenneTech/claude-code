---
name: creating-offers
description: 'Creates and edits business offers (Angebote) on the Offers platform (angebote.lenne.tech) through the offers-api MCP tools, using the account''s knowledge base for company profile, services and references: the 18 content block types, the offer lifecycle (draft/sent/viewed/template), custom HTML with Tailwind CSS and NuxtUI components (rich-component blocks), HTML embeds for click-dummies, themes, color mode and file uploads. Activates on "Angebot", "Angebot erstellen", "Angebot anpassen", offers, content blocks, the Offers API or /lt-offers:offers:create. NOT for concept folders / Konzeptmappen (use creating-concepts).'
---

# Creating Offers on angebote.lenne.tech

This skill enables Claude Code to create, optimize, and manage business offers on the Offers platform via MCP tools, for whichever company the signed-in account belongs to.

## Gotchas

- **Content block `order` values must be ascending without gaps** — Gaps in the sequence (e.g., `1, 3, 5`) cause rendering glitches on the offers frontend. When deleting a block, re-normalize remaining orders; when inserting, pick the next consecutive integer. The API does not validate this — the bug only surfaces client-side.
- **A changed global block changes every document that shows it** — A `global-ref` block shows the global's current version, so `update_global` reaches every document embedding it, including documents a customer already has. Check `get_global_references` before changing or deleting one; `delete_global` is refused while any document uses it. Create globals (`create_global`) only for content that is meant to be identical everywhere, such as a company introduction; customer-specific text stays in the document.
- **OAuth sign-ins are stored per endpoint; a failed refresh needs `/mcp`** — Claude Code stores the `offers-api` sign-in per endpoint, shared across sessions: one sign-in serves every session, and signing in again (for another tenant, say) replaces that one stored sign-in. Access tokens expire after an hour; on a **401** Claude Code refreshes the token and retries once. When the refresh fails, open `/mcp` and authenticate the server again. `/mcp` also reconnects a server that timed out while connecting. A refresh token unused for 90 days ends too. **Every connection signs in once more after the release that moved MCP onto the platform framework's endpoint (December 2026):** the earlier grants were removed with it, so the first refresh afterwards fails and `/mcp` asks for the sign-in again; the address stays the same.
  A **deploy** does not end a connection: the endpoint is stateless, so every request stands alone, a session id from before a deploy is simply ignored, and any replica answers. A `401` is the authorization case above; a `403` means the connection's tenant no longer admits you (membership removed, tenant switched off), see **One tenant per connection** below.
- **Template offers cannot be published — only duplicated** — Offers with `isTemplate: true` cannot be `mark_sent`. Attempting to publish a template silently returns the unchanged offer. To publish, first `create_from_template` to produce a regular offer, then send that one.
- **Hardcoded colors in `custom-html` break in the other color mode** — A block styled with inline colors for a light page turns unreadable when the viewer flips the theme toggle: dark headings and dark body text end up on the dark page background. `colorMode: 'light'` does not prevent this — it only sets the initial preference, the toggle stays available. Every `custom-html` block must paint its own background on the outermost element whenever it sets text colors. See [`custom-html-guide.md`](./reference/custom-html-guide.md) → "Readability in both color modes".
- **`cta.text` is rendered as plain text, not HTML** — Passing `"<p>…</p>"` prints the literal tags on the offer page. The block docs list it next to HTML-bearing fields, which invites the mistake. Pass a bare sentence. `text` blocks, `custom-html` and `faq` answers are unaffected.
- **Embedded credentials in links (`https://user:pass@host`) are blocked by Chrome** — The navigation fails with `ERR_FAILED`, so a "one-click" demo link built that way is dead on arrival for most recipients. Link the plain URL and list the basic-auth credentials next to it so the browser prompt can be answered.
- **Customer quotes must be verbatim and complete** — Shortening a `testimonial` or `reference.quote` to its "relevant" part, or silently fixing a typo in it, misrepresents a real person. Copying a quote out of an older offer is not safe either: it may already be truncated there. Pull the canonical wording from the company's own published source (the knowledge base, or the references page it links to) and diff it character by character — see [`best-practices.md`](./reference/best-practices.md) → "Customer quotes are verbatim, always".
- **File fields survive an update that omits them, so a new block inherits the old block at the same position** — `update_offer` replaces the block array, but `OfferService.update()` first runs `mergeContentBlockFiles()`, which pairs stored and incoming blocks by `${order}-${type}` and then protects every file field: `imageFileId`, `fileId`, `animationFileId`, `previewFileId`, `fileIds`, `members[].imageFileId`, `files[].fileId`. Omitting the field or sending `""` means *keep what is stored* — only an explicit `null` clears it. Because the pairing is positional, a brand-new `reference` inserted where another `reference` used to sit silently adopts that block's `imageFileId`, and the offer then shows the wrong screenshot under the new project name. Whenever a block changes identity, send a real file id or `null`, never `""`. See [`content-blocks.md`](./reference/content-blocks.md) → "File fields on update".
- **A `reference` block without an image renders an empty placeholder box** — The renderer always reserves the image column and falls back to a grey box with an image icon, which reads as broken on a customer-facing page. Every `reference` needs a real `imageFileId`. When no product screenshot exists, a purpose-built diagram is a legitimate substitute; a screenshot of a *different* project is not.

## When to Use This Skill

- User asks to create, edit, or optimize an offer/Angebot
- User references content blocks, pricing tables, or offer templates
- User mentions angebote.lenne.tech or the offers platform
- User wants to generate sharing snippets or manage offer status
- User asks about offer analytics, views, downloads, or statistics

## Skill Boundaries

| User Intent | Correct Skill |
|------------|---------------|
| Create/edit offers via MCP | **THIS SKILL** |
| Company profile, services, team, references for offers | **THIS SKILL** (the account's knowledge base) |
| Concept folder (Konzeptmappe) from workshop results | `creating-concepts` |

## Related Skills

**Works closely with:**
- `/lt-offers:offers:create` and `/lt-offers:offers:optimize` — the guided workflows built on this skill
- `creating-concepts` and `/lt-offers:offers:concept` — concept folders, which build on this skill's tools and references

## MCP Connection

All offer operations go through one MCP server, `offers-api` (`https://api.angebote.lenne.tech/mcp`), the platform's production instance with real customer-facing documents. It uses OAuth 2.1 with browser-based sign-in on first use. The `UserPromptSubmit` hook names this server for every offers prompt.

**Practising and presenting.** A "demo" in the prompt does not change the server; it means one of two things, and when the prompt does not say which, ask:
- **Practice:** the personal demo mode. `get_demo_mode` tells whether it is on, `set_demo_mode` switches it (in the app: Einstellungen → Demo-Modus). While it is on, lists, new documents and the dashboard show only demo documents, and every document created then is marked as a demo document and stays out of normal operation. Switch it on only at the user's request and say so: the app shows them only demo documents until it is off again.
- **Presentation:** a dedicated demo tenant with a fictitious company, so no real customer's document can appear in front of an audience. Choose it on the consent page (see **One tenant per connection**); afterwards sign in again with the working tenant, because the server keeps one stored sign-in.

**The consent page is the API's.** The browser opens the API's own page (not a page of the app): sign in there with e-mail and password, plus the two-factor code or a backup code when two-factor sign-in is on; for a passkey, the link "Mit Passkey oder einem anderen Verfahren anmelden" leads to the app's login page. Then choose the tenant (see below) and allow the access ("Zulassen").

**Versions instead of copies.** To revise a document the customer already has, do not duplicate it: `create_version`, change the new version with `update_offer` and its `version`, optionally write a `versionNotice` ("Gegenüber Fassung 1 geändert: …"), then `activate_version`. The customer keeps the same link and code. Earlier versions stay readable for employees; the customer sees them only after `versionAccess` releases them. Without a release and without a notice, the customer page says nothing about versions.

**One tenant per connection.** The platform keeps each company's data in its own tenant. When an account belongs to several, the consent page asks which tenant the connection works in, and lists only the account's own tenants; with one tenant it does not ask. A platform admin also sees "Ohne Mandant (nur globale Rechte)": such a connection reaches only the platform administration, the own account and the own tenants (see **Members and the platform** below). Every tool call then works in that tenant: documents, knowledge, globals, settings, analytics and uploaded files (an upload ticket stores its file in that tenant too). The tools see nothing of the other tenants. To work in another tenant, open `/mcp`, clear the server's authentication and sign in again, choosing the other tenant. `list_my_tenants` names your tenants and marks the connection's tenant with `current: true`.

**Name the tenant before the first write.** Before the first write of a task (a document, source, version, knowledge entry, global, setting, upload or the appearance), call `list_my_tenants` and name the entry with `current: true` to the user. No marked entry means a connection without a tenant, which reaches no documents: have the user sign in again and choose the tenant before anything is written. Ask which tenant is meant before writing when the marked tenant is a presentation tenant while the task is real work, or when it differs from the tenant named earlier in this session: the sign-in is shared, so signing in again in another session can switch this one too. Call it once more before `mark_sent` and `generate_snippet`, so a customer never receives a link from the wrong tenant. Its `name` is the tenant's name; the sender name the documents show is `appearance.name` (`get_appearance`).

**Everything company-specific comes from the account, not from this plugin.** Company profile, services, team, process, legal notes and past projects live in the account's knowledge base, and `get_offer_context` delivers them. Build offers from that context; when it lacks something the offer needs, ask the user rather than filling the gap with assumptions. An organization can add its own conventions on top (a skill from its internal plugin, or its CLAUDE.md); where those name a source or a rule for this company, follow them.

**Available MCP tools.** The server lists 78 tools: 76 of the platform and two of the
framework it runs on. Every tool allows exactly what the same user may do through the REST route of the same action,
never more: it takes that route's roles, and `tools/list` shows each user only the tools they may call. A tool works in
the connection's tenant. The **Who** column:

- **Member** — every member of the connection's tenant, tenant admins included
- **Tenant admin** — membership role `owner` in the connection's tenant
- **Admin or creator** — tenant admin, or whoever created the document
- **Any account** — every signed-in account, also on a connection "Ohne Mandant"
- **Platform admin** — global role `admin`, also on a connection "Ohne Mandant"; a platform admin reaches a tenant's
  content only as its member

Documents:

| Tool | What it is for | Who |
|---|---|---|
| `list_offers` | List documents (optional `status` and `kind` filters) | Member |
| `get_offer` | Get a document with all content blocks (globals resolved) and its `relatedDocuments`; returns the **effective theme** — the per-offer override when enabled, otherwise the tenant default merged in. `version` reads another version | Member |
| `create_offer` | Create a document (returns it with its access code). `kind`: `offer` (default) or `concept` — see **Two document kinds** below. Optional `theme: { enabled, light, dark }`, `colorMode: 'system' \| 'light' \| 'dark'`, `relatedDocumentIds`, `subtitle` | Member |
| `update_offer` | Update document fields and content blocks, `theme` and `colorMode`. `version` changes another version (content fields and `versionDate`/`versionNote`/`versionNotice` go there, document fields to the document); `versionAccess` (`none`/`all`/`selected`) and `releasedVersions` decide which earlier versions the customer may open | Member |
| `delete_offer` | Delete a document permanently (its links on the other side go with it) | Member |
| `mark_sent` | Mark as sent (draft → sent) | Member |
| `mark_draft` | Reset to draft (sent → draft) | Member |
| `duplicate_offer` | Clone with new slug and access code (keeps `kind` and theme, no links, current version only) | Member |
| `generate_snippet` | The covering letter: `snippet` is the finished text from the tenant's template for the kind, plus link, access code, title and kind | Admin or creator |

Access, PDF and backup:

| Tool | What it is for | Who |
|---|---|---|
| `reset_access_code` | Give a document a new access code, generated or your own (at least 8 characters). The old code stops working at once, for every session already issued | Admin or creator |
| `get_viewer_link` | The staff preview the editor's open-as-staff button gives: the customer page under the tenant's domain, where the visit records nothing. 15 minutes, this document only; never send it to a customer | Member |
| `get_pdf_link` | A **one-time link** to the PDF of a document (optionally of an earlier `version` or with another `engine`) — see **One-time links** below | Member |
| `get_backup_link` | A **one-time link** to a backup ZIP of one document (`id`), several (`ids`) or all, with their files and versions | Member |
| `restore_backup` | Restore documents from a backup ZIP uploaded with an upload ticket of purpose `backup` (`fileId`, `mode`: `create` or `overwrite`); returns the restored ids and `warnings`. The uploaded ZIP is deleted afterwards | Member |

Versions:

| Tool | What it is for | Who |
|---|---|---|
| `list_versions` | List the versions of a document: number, date, internal note, current / earlier (read-only) / draft, and the statistic an earlier version collected | Member |
| `create_version` | Create a new version from the current one; the customer keeps seeing the current one until `activate_version` | Member |
| `activate_version` | Make a version current; same link and access code, the statistic starts afresh (the old numbers stay with the replaced version) and "viewed" goes back to "sent" | Member |
| `delete_version` | Delete a version that was never current (a discarded draft) | Member |
| `import_version` | Take another document over as version 1 of this one and DELETE it (for a copy made by hand before versions existed); same tenant and kind, no templates. Irreversible | Member |

Templates:

| Tool | What it is for | Who |
|---|---|---|
| `list_templates` | List template documents | Member |
| `create_from_template` | Create a document from a template (inherits the template's `kind`), with customer data and title overridden | Member |
| `save_as_template` | Save a document as a template: a copy without customer data, titled "<title> (Vorlage)"; the document stays unchanged | Member |

Global blocks:

| Tool | What it is for | Who |
|---|---|---|
| `list_globals` | List the tenant's reusable global content blocks | Member |
| `get_global` | Get a global block with all its versions; `version` reads one of them | Member |
| `search_globals` | Search globals by text (title, description, tags) and/or category | Member |
| `get_global_references` | The documents that use a global through a `global-ref` block, in any of their versions | Member |
| `create_global` | Create a global block (version 1); documents embed it with a `global-ref` block `{ globalId, version: null }` | Member |
| `update_global` | Change a global: metadata in place; blocks become a new version (`createNewVersion: true`) or overwrite the current one. Every document showing it changes with it | Member |
| `delete_global` | Delete a global with all its versions; refused while any document uses it | Member |

Knowledge base:

| Tool | What it is for | Who |
|---|---|---|
| `list_knowledge` | List knowledge base entries (filter by category or active state) | Member |
| `get_knowledge` | Get an entry with full content, files and links | Member |
| `search_knowledge` | Search by text (title, content, tags) and/or category; returns summaries | Member |
| `create_knowledge` | Create an entry | Member |
| `update_knowledge` | Update an entry; only the fields sent change | Member |
| `delete_knowledge` | Delete an entry with its files | Member |
| `upload_knowledge_file` | Upload a file to an entry (base64) | Member |
| `remove_knowledge_file` | Remove a file from an entry and delete it | Member |

Sources and context:

| Tool | What it is for | Who |
|---|---|---|
| `get_offer_context` | Full AI context: knowledge base, global blocks and optionally a document with its sources. Call it before creating or optimizing | Member |
| `add_offer_source` | Add a source (text, link or file reference) to a document — briefing material, never shown to the customer | Member |
| `upload_offer_source_file` | Upload a file as a source (base64) | Member |
| `get_offer_sources` | Get all sources of a document | Member |
| `remove_offer_source` | Remove a source by its index | Member |

Files, animations and HTML embeds:

| Tool | What it is for | Who |
|---|---|---|
| `create_upload_ticket` | A single-use upload URL (valid 15 min) for a file sent by plain HTTP instead of base64 through MCP. `purpose`: `html-embed` (validated HTML, ≤ 5 MB), `image` (`image/*`, ≤ 10 MB), `file` (any, ≤ 25 MB), `backup` (a backup ZIP, checked by its bytes, ≤ 100 MB, only for `restore_backup`). POST multipart form-data with field `file` to the returned `uploadUrl`; the response carries the file `id` | Member |
| `add_html_embed` | Upload a self-contained HTML file (base64, ≤ 5 MB) and create an `html-embed` block in one call; takes `printHtml`, the print version that replaces the element in the PDF. For larger files use an upload ticket | Member |
| `add_lottie_animation` | Upload a Lottie JSON file (base64, ≤ 2 MB) and create a `lottie` block in one call (validates the JSON, rejects unsupported features) | Member |
| `update_lottie_animation` | Change the rendering options of an existing Lottie block (loop, autoplay, speed, alignment, max width, preview image, title) without touching the animation JSON | Member |

Analytics:

| Tool | What it is for | Who |
|---|---|---|
| `get_offer_analytics` | A document's analytics (views, downloads, scroll depth, dwell time, visits); an interactive dashboard in Claude Desktop | Admin or creator |
| `get_dashboard` | The dashboard figures: average scroll depth and time on page, total views, latest visit per document. Tenant admins see every document, members their own; optional `kind` | Member |
| `reset_offer_analytics` | Delete every recorded visit of a document and reset its view and download counts and its "viewed" status. Irreversible: confirm with the user first | Admin or creator |

Settings and appearance:

| Tool | What it is for | Who |
|---|---|---|
| `get_settings` | The tenant's settings: covering-letter template per kind (`snippetTemplates.offer`, `.concept`), PDF engine, default theme, appearance | Tenant admin |
| `update_settings` | Change the covering-letter templates and the PDF engine; fields left out stay. Same checks as the app's settings page | Tenant admin |
| `get_default_theme` | The tenant's default theme, which applies to documents without their own theme | Member |
| `set_default_theme` | Set the tenant's default theme (light/dark hex palettes); a member gets an error | Tenant admin |
| `get_appearance` | The tenant's appearance: company name, logo and icon file ids, primary and neutral colour, legal links, address, contact line, booking link. It is the sender every document shows (customer page, expiry notice, PDF); `null` when none is set | Member |
| `set_appearance` | Set the appearance. REPLACES it: read it with `get_appearance` first and send everything that should stay; `reset: true` removes it. Logos and icon are PNG or WebP (max 1 MB, icon square) uploaded with `create_upload_ticket` (purpose `image`) | Tenant admin |

Own account and own tenants:

| Tool | What it is for | Who |
|---|---|---|
| `get_profile` | Your own account: e-mail address, name, demo mode, whether two-factor sign-in is on | Any account |
| `update_profile` | Change your own first and last name. E-mail, password, two-factor and passkeys stay with the person: there is no tool for them | Any account |
| `get_demo_mode` | Whether your demo mode is on | Any account |
| `set_demo_mode` | Switch your demo mode: while on, lists, new documents and the dashboard show only demo documents | Any account |
| `list_my_tenants` | Your active tenants with your role in each; `current: true` marks the tenant this connection works in (none on a connection without a tenant) | Any account |
| `accept_invitation` | Accept an invitation with the `token` from the invitation mail; only the invited account itself, the token works once. Ask the user for the token, never guess it | Any account |

Tenant and members:

| Tool | What it is for | Who |
|---|---|---|
| `get_document_host` | The host new customer links use: the tenant's own domain while it is active, else `null` | Member |
| `get_tenant_domain` | The tenant's own domain with its state (`pending`, `active`, `failed`), read-only | Tenant admin |
| `list_members` | The active members with their role | Tenant admin |
| `list_invitations` | The open invitations | Tenant admin |
| `invite_member` | Add a person (`email`, `role`): an existing account gets an invitation it must accept, a new address an account whose access code goes only to that address by mail — never into the answer | Tenant admin |
| `change_member_role` | Change a member's role (`owner` or `member`); the last tenant admin cannot be demoted | Tenant admin |
| `remove_member` | Remove a member (not yourself, not the last tenant admin); an account left without any tenant is deleted with it. Confirm with the user first | Tenant admin |

Platform administration:

| Tool | What it is for | Who |
|---|---|---|
| `list_tenants` | Every tenant with its member count and own domain, no content | Platform admin |
| `list_accounts` | Every account with its tenants and roles, no credentials, no content | Platform admin |
| `create_tenant` | Create a tenant with its first tenant admin; a new address gets its access code by mail, never in the answer | Platform admin |
| `update_tenant` | Rename a tenant, switch it off or on | Platform admin |
| `delete_tenant` | Delete a tenant with everything it holds. First `dryRun: true` and show the user the counts, then `dryRun: false` with `confirmName` = the exact name as the user typed it | Platform admin |
| `set_tenant_domain` | Enter or change a tenant's own domain (starts `pending`) | Platform admin |
| `check_tenant_domain` | Check the domain (DNS, then a proof over HTTPS); only a passed check makes it active | Platform admin |
| `remove_tenant_domain` | Remove the domain; links already sent with it stop opening documents. Confirm with the user first | Platform admin |

From the framework:

| Tool | What it is for | Who |
|---|---|---|
| `search_tools` | Search the available tools and fetch the parameter schema of one | Any account |
| `ask_user_question` | Ask the user a clarifying question before acting | Any account |

### One-time links: PDF and backup

A tool cannot hand over a file, and a link in a chat carries no sign-in. So `get_pdf_link` and `get_backup_link` answer
a link to `/downloads/<token>` on the API: it works **once**, for **15 minutes**, without signing in; the PDF or
archive is built when it is opened, with the rights the user has then.

- Give the link to the user in the chat, to open right away. **Never put it in an e-mail** and never into a document:
  a mail scanner that opens it uses it up, and the recipient finds a dead link.
- A link that was opened or has expired is gone: ask for a new one.
- For the customer, the PDF is on the customer page itself; a one-time link is for the employee.

### Restoring a backup

1. `create_upload_ticket` with `purpose: "backup"`.
2. Upload the ZIP: `curl -F "file=@backup.zip" <uploadUrl>`. The answer carries the file `id`. The ticket accepts
   only a ZIP, recognised by its bytes, up to 100 MB.
3. `restore_backup` with that `fileId` and `mode`: `create` makes new documents (links between documents are dropped
   and named in `warnings`), `overwrite` replaces existing documents with the archive's state — confirm that with the
   user first. Show the user the `warnings`.

The uploaded ZIP is deleted after the restore, also when it fails; a new attempt needs a new upload. Only a file you
uploaded with a `backup` ticket in this tenant is accepted.

### Members and the platform

- **Members** are a tenant admin's business: `list_members`, `invite_member`, `change_member_role`, `remove_member`.
  A member calling them gets an error. An access code of a new account never appears in an answer; it reaches the
  person by mail.
- **Joining needs the person's consent.** An existing account becomes a member only through `accept_invitation`
  with the token from its own mail, on its own connection.
- **Platform administration** (`list_tenants` … `remove_tenant_domain`) needs the global role `admin`. Connect
  "Ohne Mandant" for it: such a connection reaches the platform tools, the own account and the own tenants, and no
  tenant content. A platform admin who is a member of a tenant has a member's rights there, no more.
- There is no tool for sign-in, password, two-factor or passkeys.

## Reference Files

- `${CLAUDE_SKILL_DIR}/reference/content-blocks.md` — All 18 block types with schemas (incl. `lottie`, `html-embed`) and upload-ticket usage (all four purposes)
- `${CLAUDE_SKILL_DIR}/reference/offer-model.md` — Offer model, document kinds and linked documents, status lifecycle, per-offer theme and colorMode fields
- `${CLAUDE_SKILL_DIR}/reference/knowledge-base.md` — Knowledge base schema and categories
- `${CLAUDE_SKILL_DIR}/reference/custom-html-guide.md` — HTML + Tailwind + NuxtUI guide (incl. WYSIWYG editor)
- `${CLAUDE_SKILL_DIR}/reference/theming.md` — Per-offer theme override, tenant default theme, MCP & UI workflows
- `${CLAUDE_SKILL_DIR}/reference/best-practices.md` — Content structure and examples

## Two document kinds

The platform carries two kinds in one collection, told apart by `kind`:

| | `offer` (default) | `concept` — Konzeptmappe |
|---|---|---|
| What it is | A customer offer | A worked-out concept from a workshop |
| Link | `angebote.lenne.tech/angebot/<slug>` | `konzept.lenne.tech/<slug>` |
| `pricing-table` block | yes | **rejected by the API** |
| Uploaded offer PDF (`offerPdfFileId`) | yes | **rejected by the API** |
| Wording the customer reads | „Geschütztes Angebot" … | „Geschützte Konzeptmappe" … |

What this means when working through MCP:

- **Ask which kind it is** before building content, not after. The kind decides the available
  blocks and the link, and a document that already carries a pricing table cannot be switched to
  `concept` until the block is gone — the API judges the resulting state, not the payload.
- **Never assemble the link.** `generate_snippet` returns the one that matches the kind — and,
  when the tenant has its own domain (for example `angebote.kunde.de`, set up by a platform admin
  and checked), the link on that domain for both kinds (`/angebot/<slug>`, a concept folder at
  `/<slug>`). Links already sent to the platform domains keep working.
- `duplicate_offer`, `create_from_template` and saving as a template all keep the kind, so
  templates are effectively separated by kind.
- Everything else is identical: blocks, themes, access code, analytics, and the PDF, which both kinds print from the
  rendered customer page. Only blocks that run in the browser differ on paper: an `html-embed` prints its `printHtml`
  print version, else a still image, else a hint; a `lottie` prints a still or a hint
  (`reference/content-blocks.md`, sections 17 and 18).
- **Linked documents:** `relatedDocumentIds` links an offer and a concept folder in both directions with one call,
  and the customer never sees a link. `update_offer` replaces the whole list, so send the current links plus the new
  one; `get_offer` resolves them into `relatedDocuments`. An offer that follows a concept folder reads and links it
  (`/lt-offers:offers:create`, Step 1); details in `creating-concepts` → "Linked Offers".
- Concept folders have their own skill, `creating-concepts`, with the workflow from workshop material and every rule
  that differs from offers.

## Core Workflow

### Creating a document

1. **Load context** — `get_offer_context` → Company knowledge + global blocks
2. **Decide the kind** — offer or Konzeptmappe (see above); it governs blocks, link and wording
3. **Gather requirements** — Title, customer, content, approach
4. **Additional materials?** — Ask if there are briefing docs/notes
5. **Choose approach** — From template or new
6. **Build content blocks** — Based on knowledge + briefing
7. **Create offer** — `create_offer`
8. **Store sources** — Via `add_offer_source` / `upload_offer_source_file`; both need the id from step 7
9. **Review and refine** — `get_offer` / `update_offer`
10. **Share** — `mark_sent` → `generate_snippet`; a PDF for the user comes from `get_pdf_link` (a one-time link, never by e-mail)

### Optimizing an Offer

1. **Fetch the offer** — `get_offer` with the offer ID
2. **Analyze content** — Check structure, completeness, persuasiveness
3. **Suggest improvements** — Better block order, missing sections, text quality
4. **Apply changes** — `update_offer` with improved content blocks

## Reusing Content Across Offers

Content that is **not customer-specific** belongs where every future offer can pick it up, instead of being retyped per offer. The account offers three places for it:

| Content | Where it goes | How later offers use it |
|---|---|---|
| Facts to write from: company profile, services, team, process, legal notes, past projects | Knowledge base entry (`create_knowledge`, category per [`knowledge-base.md`](./reference/knowledge-base.md)) | `get_offer_context` delivers it as context for every new offer |
| A whole offer structure for a recurring kind of project | Template offer (`isTemplate: true`) | `create_from_template` with customer overrides |
| A block that must read the same in every document (company introduction, standard terms) | Global block (`create_global`; reuse an existing one found with `list_globals` / `search_globals` first) | A `global-ref` block pointing at it; `update_global` changes every document showing it |

During creation or optimization, watch for blocks that qualify: company introduction, standard team section, "Unser Prozess", recurring FAQ items, legal notes, blocks the user has duplicated by hand. Suggest the fitting place and create the knowledge entry or template only after the user agrees:

> Dieser Inhalt ist nicht kundenspezifisch und könnte in künftigen Angeboten wiederverwendet werden. Soll ich ihn als Wissensbasis-Eintrag (oder als Vorlage) speichern?

## Analyzing Offer Performance

Use `get_offer_analytics` to check how an offer performs. In Claude Desktop, an interactive dashboard with KPI cards, charts, and download stats renders directly in the chat.

### Analytics Workflow

1. **Check performance** — `get_offer_analytics` with the offer ID
2. **Interpret metrics** — Views, scroll depth, dwell time, PDF/attachment downloads
3. **Suggest improvements** — Low scroll depth → restructure content; no downloads → better CTA placement
4. **Apply changes** — `update_offer` with optimized blocks

### Key Metrics

| Metric | Interpretation |
|--------|---------------|
| `totalViews` | How many times the offer was opened |
| `avgScrollDepth` | How far customers scroll (< 50% = content needs restructuring) |
| `avgTimeOnPage` | Engagement level (< 30s = not reading, > 5min = very engaged) |
| `pdfDownloadCount` | PDF saves (high = serious interest) |
| `attachmentDownloads` | Per-file download tracking |
| `timeToFirstViewHours` | Response time after sharing |

## Content Guidelines

- **Language**: German, unless the user or the knowledge base asks for another language. Ask the user whether to use "du" (informal) or "Sie" (formal) for addressing the customer. Default is **siezen** (formal). Avoid direct address where possible.
- **Structure**: Start with greeting/intro, then main content, end with CTA
- **Block order**: text → image/video → pricing-table → testimonial/reference → cta
- **Pricing**: Always use `pricing-table` block for prices, not inline text
- **File references**: Reference existing `fileId` values, or upload new files via `create_upload_ticket` + HTTP POST (recommended), `add_html_embed` / `add_lottie_animation` (small files, base64).

## Pre-Submission Checklist

- [ ] Offer has a meaningful title
- [ ] Content blocks are properly ordered (ascending `order` from 0)
- [ ] All blocks have `visible: true` unless intentionally hidden
- [ ] Customer name/company is set if known
- [ ] `validUntil` date is set if offer has an expiration
- [ ] No duplicate block titles
- [ ] Every `html-embed` has a `printHtml` holding all of its content, and a `caption`; a `previewFileId` only where
  there is no print version. One image is one state — for a multi-step demo almost nothing reaches the paper
- [ ] `showInToc` set deliberately per block: `true` for main sections, `false` for diagrams, dividers and the
  closing call to action
- [ ] CTA block included at the end
