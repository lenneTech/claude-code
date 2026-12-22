---
name: theming
description: Per-offer and per-tenant default theme configuration on the offers platform — light/dark palettes, MCP tools, UI workflows, and PDF rendering rules
---

# Theming — Per-Offer & App-Wide

Two layers of theme configuration coexist:

1. **Per-offer theme** — A single offer carries its own light/dark palette via `offer.theme`.
2. **Tenant default theme** — The default of the company's tenant in `settings.defaultTheme` (settings are kept per tenant) that applies to every offer that does not have its own theme enabled.

Both layers use the same shape so the merge logic stays simple.

## Theme Shape

```ts
type ThemeColors = {
  background: string; // hex, e.g. "#ffffff"
  foreground: string;
  primary: string;
  secondary: string;
  neutral: string;
  success: string;
  info: string;
  warning: string;
  error: string;
};

type Theme = {
  enabled: boolean;       // per-offer only — toggles override on/off
  light: ThemeColors;
  dark: ThemeColors;
};
```

All 9 color slots map to NuxtUI v4 design-token families. The frontend expands each anchor color into a full Tailwind 50–950 scale (HSL lightness curve anchored at L500), then writes the values into `--ui-color-*` CSS variables scoped to the offer page.

**Hex format.** Always 6-digit lowercase (`#rrggbb`). The validator rejects shorthand (`#fff`) and uppercase variants — keep the wire format predictable.

## Effective Theme Resolution

Order applied at render time (browser, PDF, share-preview):

1. **Per-offer override**, if `offer.theme.enabled === true` and both `light` and `dark` palettes are present.
2. **Tenant default** (`settings.defaultTheme` of the document's tenant), otherwise. A slot the default leaves open — primary or neutral — is filled from the tenant's **appearance** colours (`set_appearance`), so a company that only set its brand colour still gets it on every document.
3. **Platform fallback** (the platform's built-in palette), if no settings default has been configured yet.

The API merges the resolved theme into the offer payload before sending it down — `get_offer` and `findBySlug` both apply this. Consumers (the browser view, and the PDF printed from it) never need to read settings directly; they always see a fully resolved `theme.light` / `theme.dark`.

## Forced Color Mode (`offer.colorMode`)

Orthogonal to the palette: `offer.colorMode` (`'system' | 'light' | 'dark'`, default `'system'`) decides **which** of the two palettes the customer-facing page uses.

- `'system'` — follows the visitor's browser/OS preference.
- `'light'` / `'dark'` — the offer page sets the Nuxt color-mode preference on load, overriding the visitor's preference.

Use a forced mode when the offer design is tuned for one appearance (e.g. a brand-heavy light design for a corporate customer). Configure it via `create_offer` / `update_offer` (`colorMode` field) or in the offer editor's color card (radio group: Browser-Default / Hell / Dunkel). PDFs are unaffected — they always render the light palette.

### Per-offer

- **`create_offer`** — Accepts an optional `theme: { enabled, light, dark }`. Both color sets are required if `theme` is present, even when `enabled: false` (so toggling on later does not need a follow-up update).
- **`update_offer`** — Accepts the same `theme` object. Pass `theme: null` (or omit and the field stays untouched) to clear nothing; pass `theme: { enabled: false, ... }` to keep the colors but stop applying them.
- **`get_offer`** — Returns the **effective theme** (resolved per the rules above). The raw per-offer record is preserved on the document but the response always carries usable colors for both modes.
- **`duplicate_offer`** — Carries the per-offer theme over verbatim.

### Tenant default

- **`set_default_theme`** — Writes `settings.defaultTheme = { light, dark }`. Settings belong to a tenant, so this writes the caller's tenant only. Tenant admins only (`owner`): the tool checks it like `PATCH /settings` and answers a member with an error. `enabled` is not part of the settings shape — the default is always "on" for offers without an override.
- **`get_default_theme`** — Reads the current default. Returns `null` if no default has been configured yet; the renderer then fills primary and neutral from the tenant's appearance colours, if set, and uses the platform palette for everything else.

### Tenant appearance

- **`set_appearance`** / **`get_appearance`** — the tenant's name, logos, icon, `primaryColor` / `neutralColor` (a Tailwind palette name such as `blue` or `emerald`, or `#rrggbb`), legal links, address, contact line and booking link. The admin UI, the customer page ("Ein Angebot von", footer, "Termin vereinbaren"), the expiry notice and the PDF show it as the sender — nothing names lenne.Tech by itself any more. Tenant admins set it; `set_appearance` replaces the whole appearance.
- Its colours are a brand, not a theme: they only fill what the tenant default leaves open. To colour ONE document differently, use the per-offer `theme`.

### Example — create with theme

```json
{
  "title": "Webrelaunch — Beispiel GmbH",
  "customerName": "Beispiel GmbH",
  "theme": {
    "enabled": true,
    "light": {
      "background": "#ffffff",
      "foreground": "#111827",
      "primary": "#0f766e",
      "secondary": "#475569",
      "neutral": "#64748b",
      "success": "#10b981",
      "info": "#0ea5e9",
      "warning": "#f59e0b",
      "error": "#ef4444"
    },
    "dark": {
      "background": "#0b1220",
      "foreground": "#e5e7eb",
      "primary": "#2dd4bf",
      "secondary": "#94a3b8",
      "neutral": "#64748b",
      "success": "#34d399",
      "info": "#38bdf8",
      "warning": "#fbbf24",
      "error": "#f87171"
    }
  },
  "contentBlocks": [ /* ... */ ]
}
```

### Example — set the platform default

```json
// set_default_theme
{
  "light": { "background": "#ffffff", "foreground": "#0a0a0a", "primary": "#fb6500", ... },
  "dark":  { "background": "#0b0b0b", "foreground": "#fafafa", "primary": "#ff8147", ... }
}
```

## UI Workflows

### Per-offer editor

- Card on the offer detail page (`/app/offers/[id]`).
- A toggle "Eigene Farben verwenden" controls `theme.enabled`. When off, the picker grid collapses to keep the editor compact, but the color values **are preserved** so toggling back on does not lose work.
- Two reset buttons:
  - "Auf Standard zurücksetzen" — restores the **tenant default** (or platform fallback if none configured).
  - "Auf Plattform zurücksetzen" — restores the platform's built-in palette regardless of the settings default.
- Light and dark are edited in parallel side-by-side; previewing the offer respects the OS color-scheme.

### Settings page (tenant admins)

- Route: `/app/settings/theme` — listed as a "Standardfarben" tile on `/app/settings` (only visible to tenant admins, the membership role `owner` in the active tenant via `useActiveTenant().isOwner`; the platform role `admin` grants nothing here).
- Reuses the same `<OfferThemeEditor>` component with `hide-toggle` and `reset-to-platform-only`. Saving calls `set_default_theme` under the hood and refreshes the cached defaults via the `useOfferThemeDefaults` composable.

## PDF Rendering

The PDF is printed from the rendered customer page, so it carries the same resolved theme (per-offer override merged over the tenant default) as the browser view. Brand colors come from theme lookups rather than hardcoded hex codes (such as `#fb6500`), so a customer-specific PDF matches the on-screen experience.

**`primary` is the tone that FILLS a button or a badge; text gets a darker step derived from it.** The platform's own `#fb6500` measures 3.02:1 on white, below the 4.5:1 of WCAG AA, so a heading or a label coloured with it is unreadable to the standard — the renderer therefore uses the scale's step 700 wherever the accent carries text, online and in the PDF alike. There is nothing to configure for any brand tone: pick the tone you would put on a button, and the text tone is derived from it. That holds for light colours too — a step that would read below 4.5:1 (mint `#10b981` at step 700: 2.90:1) is darkened in light mode, lightened in dark mode, until it reaches it, online and in the PDF; the fill keeps your colour.

**Light palette only.** PDFs render in light mode regardless of the customer's OS preference and of the document's `colorMode` preset. The dark palette is preserved on the document (for the browser view) but not consulted during printing.

## Frontend Token Bridge

`projects/app/app/utils/offer-theme.ts` is the single place where theme values become CSS:

- `hexToHsl` / `hslToHex` — color-space conversions
- `generateColorScale(anchor)` — produces a Tailwind-style 50…950 scale
- `buildCssVarsForMode(colors)` — emits one block of `--ui-color-{family}-{step}` variables
- `buildOfferThemeCss(theme)` — emits a `<style>` block scoped to `[data-offer-theme="active"]` containing both light and dark variable sets
- `applyThemeReset(current, scope, defaults)` — pure function used by the Reset buttons

Because the CSS scope is data-attribute-driven, the offer page can opt in/out at runtime without re-rendering, and the rest of the app (dashboard, settings, etc.) remains unaffected by an offer's palette.

## Test Coverage

| Layer | File |
|-------|------|
| Backend offer model | `projects/api/tests/modules/offer-rest.e2e-spec.ts` (theme persistence, validation) |
| Backend default theme | `projects/api/tests/modules/offer-theme-rest.e2e-spec.ts` (settings + per-offer merge, RBAC on `set_default_theme`) |
| Backend PDF | `projects/api/tests/modules/pdf-rest.e2e-spec.ts` (color resolution path) |
| Backend MCP | `projects/api/tests/modules/mcp-rest.e2e-spec.ts` (theme passthrough on create/update, `set_default_theme` / `get_default_theme`) |
| Frontend utils | `projects/app/tests/unit/offer-theme.spec.ts` (HSL math, scale generation, reset logic) |
| Frontend story | `projects/app/tests/e2e/offer-theme-story.spec.ts` (toggle, color picker, collapse-when-disabled, reset buttons) |

## Common Pitfalls

- **Setting only `light` without `dark`** — the API rejects partial palettes. Always send both.
- **Forgetting `enabled: true`** — colors land in the document but the renderer ignores them and falls back to the default. This is by design (so users can stash a palette without applying it).
- **Calling `set_default_theme` as a member** — the tool refuses it with an error, because only tenant admins may change the tenant's settings. Ask a tenant admin instead of retrying. An MCP tool never allows more than the same action in the app.
- **Expecting `get_offer` to return the raw override** — it returns the effective theme. Read the offer document directly only if the distinction matters (rare).
- **Stale MCP tool definitions** — a long-lived session keeps the tool schemas from its handshake. If `create_offer` / `update_offer` do not accept `theme`, reconnect the MCP server so the client re-handshakes.
