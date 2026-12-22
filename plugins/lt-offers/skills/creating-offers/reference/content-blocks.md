# Content Block Types Reference

All 18 supported content block types for offers and templates. Each block has:

```typescript
{
  type: string;        // Block type identifier
  title?: string;      // Display title (shown in TOC)
  content: object;     // Type-specific content (see below)
  order: number;       // Sort position (0-based, ascending)
  visible: boolean;    // Whether the block reaches the customer at all
  showInToc?: boolean; // Whether block appears in table of contents
}
```

`visible: false` is not a display toggle. The public endpoint strips those blocks from the
response server-side (including inside a resolved `global-ref`), so the content never reaches
the customer's browser. A hidden block is still stored and still visible to employees.

Do not park a customer-facing asset in a hidden block to keep it referenced. The file stays
referenced for cleanup purposes, but delivery of files is moving to visible blocks only, so a
customer will no longer be able to load it.

---

## 1. `text` — Rich Text

```json
{ "html": "<p>Rich text content with <strong>formatting</strong></p>" }
```

HTML from TipTap editor. Supports headings, bold, italic, links, lists, blockquotes.

---

## 2. `image` — Single Image

```json
{ "fileId": "gridfs-file-id", "alt": "Description", "caption": "Optional caption" }
```

References an uploaded image via GridFS file ID.

---

## 3. `gallery` — Image Gallery

```json
{ "fileIds": ["file-id-1", "file-id-2", "file-id-3"] }
```

Multiple images displayed as a gallery grid.

---

## 4. `video` — Embedded Video

```json
{ "provider": "youtube", "url": "https://www.youtube.com/watch?v=..." }
```

Provider: `youtube` or `vimeo`. URL is the full video URL.

---

## 5. `download` — Downloadable Files

```json
{
  "files": [
    {
      "fileId": "gridfs-file-id",
      "fileName": "Projektplan (PDF)",
      "description": "Optional short description shown below the file name",
      "includeInPdf": true
    }
  ]
}
```

List of downloadable files. Upload files beforehand via `create_upload_ticket` + HTTP POST (see Block Usage Tips).

`includeInPdf` (default `true`) puts the file into the PDF of the document, and how depends on the file itself, not on its name:

- **PDF** — appended after the printed document.
- **Image** (PNG, JPEG, GIF, WebP) — printed in the chapter „Anhang" at the end of the document, at about the size it would have on the page.
- **Anything else** (Word, Excel, ZIP, SVG, an encrypted PDF) — named in that chapter with a short note that it can be downloaded on the document page.

The table of contents ends on „Anhang" and lists every appended PDF and printed image with its page. Set `includeInPdf: false` for a file the PDF should not carry at all, such as a large archive or an internal working file. The uploaded offer PDF (`offerPdfFileId`) is never appended. In the PDF, „Herunterladen" leads to the document page, where the reader enters the access code.

---

## 6. `cta` — Call to Action

```json
{ "buttonLabel": "Jetzt kontaktieren", "buttonUrl": "https://...", "text": "Optional text above button" }
```

Action button with optional descriptive text.

`text` is **plain text, not HTML**. The editor field is a plain textarea and the renderer prints
the value as text, so any markup you put here shows up literally as `<p>…</p>` on the customer's
page. This example used to show HTML, which is how that happened.

---

## 7. `divider` — Horizontal Separator

```json
{ "style": "line" }
```

Style options: `line`, `dots`, `space`.

---

## 8. `team` — Team Members

```json
{
  "members": [
    { "name": "Max Mustermann", "role": "Lead Developer", "bio": "Zehn Jahre Erfahrung mit Vue und NestJS.", "imageFileId": "" }
  ]
}
```

Team member cards with photo, name, role and an optional short bio.

---

## 9. `testimonial` — Customer Quote

```json
{ "author": "Anna Schmidt", "company": "Firma GmbH", "quote": "Hervorragende Zusammenarbeit!" }
```

---

## 10. `timeline` — Milestones

```json
{
  "milestones": [
    { "title": "Kickoff", "description": "Projektstart und Anforderungsanalyse", "date": "Q1 2026" }
  ]
}
```

---

## 11. `faq` — Questions & Answers

```json
{
  "items": [
    { "question": "Wie lange dauert das Projekt?", "answer": "Ca. 3 Monate ab Projektstart." },
    { "question": "Was schlagen Sie vor?", "answer": "<p><strong>Vorschlag:</strong> Stufe 1 mit <code>min</code> Konfiguration.</p>" }
  ]
}
```

`answer` may be HTML, exactly like a `text` block: paragraphs, `<strong>`, `<em>`, lists, `<a>`,
`<code>`. Same sanitising and the same prose styles, online and in the PDF (DEV-3444). Plain text
keeps working unchanged — including `<`, `>` and `&` in running text, so „a < b" and „Q&A" come
out as written, and a newline becomes a line break instead of collapsing into a space.

A value counts as HTML once it carries a closing tag or a `<br>`. That is the one edge to know:
an answer whose plain prose talks ABOUT `<br>` is read as markup. Write it as `&lt;br&gt;` if you
mean the characters.

`question` is plain text.

**Before DEV-3444 the answer was plain text and the tags were visible to the customer.** On one
customer's concept folder nine answers had to be flattened to plain text for exactly that reason,
which cost them the emphasis they were written for. If you are reading this in a checkout where
the feature has not landed yet, treat the answer as plain text.

---

### Which fields are plain text

Only five fields in the whole catalogue carry HTML: `text.html`, `custom-html.html`,
`rich-component.html`, `html-embed.printHtml` and `faq.items[].answer`. Plus the document's own
`greeting` and `description`.

Everything else is interpolated as text and shows its markup if you write any:

| Block | Plain-text fields |
| --- | --- |
| `faq` | `question` |
| `cta` | `text`, `buttonLabel` |
| `timeline` | `milestones[].title`, `.description`, `.date` |
| `image` | `alt`, `caption` |
| `gallery` | — (ids only) |
| `testimonial` | `quote`, `author`, `company` |
| `team` | `members[].name`, `.role`, `.bio` |
| `reference` | `projectName`, `description`, `quote`, `quoteAuthor` |
| `download` | `files[].fileName`, `.description` |
| `html-embed` | `caption` |
| `pricing-table` | `items[].name`, `.price`, `.description` |
| `lottie` | — (ids and numbers only) |

Rich text belongs in `text`, `custom-html` or a FAQ answer. Putting markup anywhere else means
the customer reads the tags.

---

## 12. `reference` — Project Showcase

```json
{
  "projectName": "Projekt X",
  "description": "Beschreibung des Referenzprojekts",
  "imageFileId": "",
  "imagePosition": "left",
  "quote": "Tolles Ergebnis!",
  "quoteAuthor": "Kunde Y",
  "quoteCompany": "Firma Z",
  "tags": ["Web", "Mobile"],
  "url": "https://example.com"
}
```

All fields optional except `projectName`. `imagePosition`: `left` or `right`.

`imageFileId` is optional in the schema but required in practice: the renderer always reserves the image column, and without a file it draws an empty grey placeholder box next to the text. Give every `reference` a real image. Where no product screenshot exists, a purpose-built diagram works; another project's screenshot does not. The `""` in the example above is the *initial* value for a new block — on an update it means "keep the stored image", see "File fields on update" below.

---

## 13. `global-ref` — Global Block Reference

```json
{ "globalId": "mongodb-object-id", "version": null }
```

References a reusable global content block. `version: null` = latest version.

Use `list_globals` to find available globals, then reference by ID.

---

## 14. `custom-html` — Free-form HTML

```json
{ "html": "<div class=\"p-4 bg-primary-50 rounded-lg\"><p>Custom styled content</p></div>" }
```

Pure HTML + Tailwind CSS classes. Sanitized with DOMPurify on render. No Vue components.

**File-URL tokens.** Use `{{fileUrl:<24-hex-id>}}` to embed GridFS images / PDFs without baking a host into the stored HTML. The frontend renderer and the WYSIWYG editor expand these tokens at render time, and so does the PDF, which is printed from the rendered page. Example: `<img src="{{fileUrl:69e9c4b6014c53740c761ca5}}" alt="Screenshot">`.

**Editor UX.** The block has two synchronised surfaces in the offer editor:
- "Visuell" — Squire-based WYSIWYG that **preserves any HTML you put in** (divs, inline `style="..."`, tables, classes). Toolbar covers bold/italic/strike/code, headings 1–3, lists, quotes, links and clear-format. Image tokens render as real images via the bridge above.
- "Quellcode" — CodeMirror with HTML-Beautify, for power-users.

Both modes feed the same `content.html` field. Squire's contract is "no schema-rewrite", so a complex hand-built layout survives a Visual ↔ Source roundtrip intact — see [`custom-html-guide.md`](./custom-html-guide.md).

---

## 15. `rich-component` — HTML with NuxtUI Components

```json
{
  "html": "<UCard><p>Card content with <UBadge>Status</UBadge></p></UCard>",
  "allowedComponents": ["UCard", "UBadge"]
}
```

HTML + Tailwind CSS + whitelisted NuxtUI components.

**In the PDF as online.** The PDF is printed from the rendered customer page, so the block appears as in the browser,
in the light palette.

**Whitelisted components:** UButton, UBadge, UIcon, UCard, UAlert, UAccordion, UAvatar, UDivider, UProgress, UMeter, UChip, UKbd, USeparator

---

## 16. `pricing-table` — Pricing Items

```json
{
  "currency": "EUR",
  "items": [
    { "name": "Website-Design", "description": "Responsive Design nach Figma-Vorlage, pauschal", "price": 5000 },
    { "name": "Entwicklung", "description": "Frontend + Backend, pro Stunde", "price": 120 }
  ]
}
```

`price` is a **number** or a **text**. A number prints in German notation with the currency after it
(`13500` → „13.500 EUR“, `1450.5` → „1.450,50 EUR“), on the customer page and in every PDF engine. A text
prints exactly as stored (`"ab 390 / Monat"`), followed by the currency only when it contains a digit, so
`"auf Anfrage"` stays „auf Anfrage“. Send amounts as numbers; a text such as `"13.500"` is not
reformatted. The editor's pricing editor stores German input („13.500“, „1.450,50“) as a number.

**Offers only.** A concept folder (`kind: "concept"`) rejects this block: `create_offer` and `update_offer` fail, and
switching an existing offer to `concept` fails as long as the block is present. Prices for a concept folder's next
step belong in the linked offer.

---

## 17. `lottie` — Lightweight JSON Animation

```json
{
  "animationFileId": "69e9c4b6014c53740c761ca5",
  "loop": true,
  "autoplay": true,
  "speed": 1,
  "alignment": "center",
  "maxWidth": 600,
  "previewFileId": "69e9c4b6014c53740c761cab"
}
```

Renders a [Lottie](https://lottiefiles.com/) JSON animation. Auto-plays only once it scrolls into view (`IntersectionObserver`), so a long offer page stays cheap to render. PDFs and the email-share preview cannot run JS animations. The PDF prints a still instead, in this order:

1. **`previewFileId`** — author-uploaded PNG/JPG (recommended when the motif matters).
2. **Auto-snapshot** — when `previewFileId` is empty, the first PDF captures the animation's first frame and stores it as the block's `previewFileId`, so every later PDF reuses it.
3. **Framed hint** — „<block title> — Animation, online zu sehen", only when no image can be captured.

**Constraints**
- Max 2 MB per JSON file (rejected at upload).
- Static validator strips unsupported features (3D, expressions, large embedded raster assets) and warns the author.
- `maxWidth` is clamped to 640 px so a hostile payload cannot blow up the layout.
- `alignment`: `'left' | 'center' | 'right'`.

**Authoring path.** The MCP tool `add_lottie_animation` does the upload + block creation in one call (it validates the JSON, surfaces unsupported-feature warnings, and inserts the block at the requested `order`). `update_lottie_animation` swaps the JSON of an existing block atomically.

---

## 18. `html-embed` — Self-contained Interactive HTML (Click-Dummies)

```json
{
  "fileId": "gridfs-file-id",
  "fileName": "klick-dummy.html",
  "height": 950,
  "hint": "Am besten im Vollbildmodus ausprobieren",
  "caption": "Optional caption shown below the embed",
  "printHtml": "<div style=\"display:grid;gap:16px\">…all states, printable…</div>",
  "previewFileId": ""
}
```

Renders an uploaded, self-contained HTML file (e.g. an interactive click-dummy or prototype) inside a sandboxed iframe on the offer page. The frontend fetches the file and injects it via `srcdoc` with `sandbox="allow-scripts"` (no `allow-same-origin`), so embedded scripts run isolated from the offers app. A fullscreen button is provided.

`hint` (optional) renders a highlighted note with a fullscreen icon directly *above* the embed — use it to point users at the fullscreen button before they interact. `caption` (optional) renders a muted line *below* the embed.

**Constraints**
- The HTML must be **fully self-contained**: inline all CSS/JS, embed fonts and images as data URIs. External `<script src>`, external stylesheets and remote media trigger upload warnings (they will not load reliably in the sandbox).
- Max 5 MB per file; upload validator checks UTF-8 and HTML structure.
- `height` is clamped to 200–1600 px.
- PDFs cannot run the embed. Three printed forms, most complete first:
  1. **`printHtml` — the print version. Write one for every embed.** Static HTML holding everything the demo can show: every step, every row, every case. It replaces the element in the PDF and is ordinary DOM, so page numbers, the table of contents and the footer pick it up by themselves. Sanitised and styled exactly like a `custom-html` block (same DOMPurify defaults, same theme classes), so inline styles survive — `white-space: pre-wrap`, `background: transparent`, `color: inherit`, `break-after`, `break-inside`, `overflow-x` all work and are what keep tables on the page and bold passages visible inside a `<pre>`. Online it is **not** rendered at all, not even hidden in the DOM.
  2. `previewFileId` (author-uploaded PNG/JPG) — the **fallback**, not the goal. One image is one state: for a simulator with eight steps or a matrix with 36 justifications, nearly everything is missing from the paper. This is what `printHtml` exists to replace.
  3. Otherwise a framed hint „<block title> — interaktiv, online abrufbar" („Interaktive Demo" without a title).

  Same for offers and concept folders. `caption` is printed in every case; `hint` is dropped once `printHtml` takes over, because it asks the reader to interact and there is nothing to click on paper.
- **Generate the print version from the same data the demo uses, do not retype it.** The pattern, not a file in this repository: keep a small generator next to the diagram's own sources in the project that owns them, walking their data and helper functions, so no state can be missing and the PDF cannot drift from the online version. Where no such source exists — a hand-built click dummy — write the print version by hand and accept that both have to be kept in step; that is the cost the generator removes, and the reason to prefer one.

**Authoring paths**
- **MCP one-shot:** `add_html_embed` uploads base64 HTML and inserts the block in one atomic call (same insert-at-order pattern as `add_lottie_animation`). It takes `printHtml` too, so the block is complete after one call. Suitable for small files only — base64 through a tool call gets unwieldy fast.
- **Recommended for real files:** `create_upload_ticket` with `purpose: "html-embed"`, then `POST` the file via HTTP to the returned `uploadUrl` (multipart field `file`), then reference the returned file `id` as `fileId` in an `update_offer` call. `printHtml` goes into the same `update_offer` call — it is plain text in `content`, so it needs no upload.
- **Editor:** the block editor accepts direct `.html` uploads and manages height, caption, preview image and the print version. The field „Druckfassung (HTML)" offers the same two surfaces as the „Individuelles HTML" block (editable preview plus source view), and the editor warns about a block that carries neither a print version nor a preview image.

The field is named `fileId` on purpose: orphan-file cleanup and backup remapping treat it like every other file reference automatically.

---

## Block Usage Tips

- **Order**: Start at 0, increment by 1
- **Visible**: Always `true` unless intentionally hiding (e.g., draft blocks)
- **ShowInToc**: Set to `true` for major sections, `false` for dividers/small blocks. It arrives over MCP since DEV-3422 — before that the server dropped the key silently and every block created this way ended up in the table of contents, whatever was sent. If a document created before that fix has stray entries, re-send its blocks with `showInToc` and they disappear.
- **Unknown block keys are rejected by name** (DEV-3422). A block has exactly six properties: `type`, `title`, `content`, `order`, `visible`, `showInToc`. A typo in one of them now fails the call with a message naming the key and the block, instead of being dropped. `content` stays a free object — it differs per block type.
- **File references**: Use existing `fileId` values from uploaded files. For Lottie files, use `add_lottie_animation`; for HTML embeds, use `add_html_embed` or an upload ticket; for offer-source files (briefing material, NOT content blocks) use `upload_offer_source_file`.
- **Uploading new files via MCP**: `create_upload_ticket` (`purpose`: `"html-embed"` | `"image"` | `"file"` | `"backup"`) returns a single-use upload URL valid for 15 minutes. `POST` the file as multipart form-data (field `file`) to that URL — no session required, the token IS the authorization. Purpose selects the server-side validation: `html-embed` (validated HTML, ≤ 5 MB), `image` (`image/*`, ≤ 10 MB), `file` (any type, ≤ 25 MB), `backup` (a backup ZIP, recognised by its bytes, ≤ 100 MB; its file id is only for `restore_backup`, never for a block). Caveat: `curl` sends `application/octet-stream` for less-common extensions like `.webp` — set the MIME type explicitly (`-F "file=@shot.webp;type=image/webp"`), otherwise an `image` ticket rejects the upload with 400 and the single-use ticket is burned.
- **Image tokens**: Inside `text`, `custom-html`, `rich-component` blocks, embed GridFS images via `{{fileUrl:<24-hex-id>}}` — the renderer expands these at view/PDF time and keeps the HTML portable across environments.
- **Jump marks**: A long document can carry its own navigation. Give the target an `id`
  (`<p id="simulator">`, `<h2 id="auf-einen-blick">`) and link to it with `<a href="#simulator">`.
  The `id` survives sanitation, the link stays in the same tab, and the browser stops a little
  short of the viewport edge so the target is readable. Deep links work too: a customer link with
  `#simulator` appended lands at that spot, including after the access code has been entered.
  Every other link in block HTML opens in a new tab, which is why a jump mark must be written as
  a same-page href — `https://angebote.lenne.tech/angebot/abc#simulator` as a full URL would open
  a second tab, and that tab asks for the access code again.

---

## File fields on update

`update_offer` replaces the whole block array, but the API does not take file references at face value. `OfferService.update()` (`projects/api/src/server/modules/offer/offer.service.ts`) runs `mergeContentBlockFiles()` first: it pairs each stored block with the incoming block at the same `${order}-${type}`, then merges these fields from the stored block into the incoming one.

| Field | Blocks |
|---|---|
| `fileId` | `image`, `html-embed` |
| `imageFileId` | `reference` |
| `animationFileId` | `lottie` |
| `previewFileId` | `lottie`, `html-embed` |
| `fileIds` | `gallery` |
| `members[].imageFileId` | `team` (per index) |
| `files[].fileId` | `download` (per index) |

**`printHtml` is NOT in this table, and that has a consequence worth planning for.** It is text,
not a file reference, so nothing merges it back: an `update_offer` that re-sends an `html-embed`
block without `printHtml` **clears the print version**. That is the documented semantics of
"replaces the whole block array" and it applies to `caption`, `hint` and `height` just the same —
but a print version can be 38 kB, so the temptation to leave it out when changing only the height
is real, and the loss is silent. Read the block with `get_offer` first and send `printHtml` back
with it, or re-generate it from its source data in the same step.

Three values, three meanings:

| Sent | Result |
|---|---|
| field omitted | stored value is kept |
| `""` (or `[]` for `fileIds`) | stored value is kept |
| `null` | stored value is cleared |

This exists so a caller can update a block's text without knowing its file ids. It bites in two situations:

- **A block changes identity at a position that already held its type.** Insert a new `reference` at an order previously occupied by another `reference` and it silently inherits that block's `imageFileId` — the offer shows one project's screenshot under another project's name. The pairing is by position and type only; the content is never compared.
- **Clearing an image looks like it worked.** Sending `imageFileId: ""` returns `200` and changes nothing. Read the block back after the write and check the id, or send `null`.

When a block changes identity, always send an explicit value: a real file id, or `null`.

Orphan cleanup runs off the same pass — a file id that disappears from the block array and is not referenced by any other offer is deleted from GridFS. So clearing a file field with `null` may permanently remove the file, not just the reference.
