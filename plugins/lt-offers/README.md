# offers — Claude Code Plugin

Skills and Commands for creating and managing business offers on [angebote.lenne.tech](https://angebote.lenne.tech) and concept folders (Konzeptmappen) on konzept.lenne.tech via MCP tools. Everything company-specific (profile, services, team, references) comes from the signed-in account's knowledge base, so the plugin works for any company with an account on the platform.

## Installation

In a Claude Code session:

```
/plugin marketplace add lenneTech/claude-code
/plugin install lt-offers@lenne-tech
```

## MCP Server

| Server | Type | Purpose |
|--------|------|---------|
| `offers-api` | http | Everything a user can do in the app, with the same rights: documents and their versions, templates, global blocks, knowledge base, sources and uploads, one-time PDF and backup links, restore, analytics, settings and appearance, the own account, members, and for platform admins the platform administration |

The server signs in through OAuth in the browser on first use, on the API's consent page: sign in, choose the tenant the connection works in, allow. To work in another tenant, re-authorize the server in `/mcp` and choose that tenant. The full tool list, with who may use each tool, is in the `creating-offers` skill.

**Practising and presenting:** practise in the personal demo mode (`set_demo_mode`, or Einstellungen → Demo-Modus in the app): while it is on, lists, new documents and the dashboard show only demo documents, and documents created then are marked as demo documents. Present from a dedicated demo tenant with a fictitious company, chosen on the consent page when the server is authorized.

## Your company data

The plugin carries no company data of its own. Offers are written from the account's knowledge base (`get_offer_context`):

- **Company, services, team, process, legal** — one knowledge entry per topic, in the matching category
- **References and testimonials** — a `portfolio` entry holding the quotes or linking to the page that publishes them; quotes are copied from that source word for word
- **Recurring offer structures** — template offers, used via `create_from_template`

When an offer needs something the knowledge base lacks, the workflows ask and offer to store the answer, so the next offer has it.

## Skills

### `creating-offers`

Creates and edits business offers with all content block types (text, pricing-table, cta, rich-component, etc.), offer lifecycle management (draft/sent/viewed/template), and custom HTML with Tailwind CSS + NuxtUI components via `rich-component` blocks. Activates automatically when working with offers, content blocks, or the offers API.

### `creating-concepts`

Creates concept folders (Konzeptmappen): protected, designed documents that hand workshop results to a customer under konzept.lenne.tech. Turns workshop notes, transcripts and whiteboard photos into sources, proposes an outline, builds blocks and theme, links the folder to the offer it is based on, and keeps internal notes in sources, never in a block. Shares the block, theme and custom-HTML references of `creating-offers`.

## Commands

| Command | Description |
|---------|-------------|
| `/lt-offers:offers:create [customer]` | Guided workflow to create a new offer (gather requirements, build blocks, publish) |
| `/lt-offers:offers:concept [customer-or-topic]` | Guided workflow to create a concept folder from workshop material (linked offer, sources, outline, blocks, sharing text) |
| `/lt-offers:offers:optimize [offer-or-concept-id]` | Analyze and improve an existing offer or concept folder across 5 quality dimensions |

All commands have `disable-model-invocation: true` set — they are user-triggered only and never auto-invoked.

## Hooks

One `UserPromptSubmit` hook injects skill context automatically:

- **detect-offers-project** — Activates when offer-related keywords or a concept folder („Konzeptmappe", konzept.lenne.tech) appear in the prompt, names the matching skill, and names the `offers-api` MCP server and where its tenant is chosen. „Konzept" alone does not fire

## Reference

- [angebote.lenne.tech](https://angebote.lenne.tech) — The offers platform
- [lenne.tech](https://lenne.tech) — lenne.tech GmbH
