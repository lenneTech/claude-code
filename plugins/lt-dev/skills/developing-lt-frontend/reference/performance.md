# Page Speed (PageSpeed / Lighthouse)

Rules that keep a public page fast, and how to check them. They apply to Nuxt and Angular alike; the code is Nuxt.

## Table of Contents

- [What makes the difference](#what-makes-the-difference)
- [Images](#images)
- [Compression](#compression)
- [JavaScript](#javascript)
- [Accessibility and SEO audits](#accessibility-and-seo-audits)
- [Measuring](#measuring)

---

## What makes the difference

Measured on a live project (2026-12, start page, PageSpeed Insights: mobile 85 to 100, desktop 77 to 100, 8.1 MB to
about 0.5 MB), in this order:

1. Images in the size they are shown in, as WebP (hero image 957 KB to 28-81 KB)
2. JS and CSS compressed (CSS 244 to 28 KB, main JS 536 to 153 KB)
3. HTML compressed (114 to 15 KB)
4. Fixed dimensions on every image (layout shift 0.13 / 0.25 to 0)
5. Large dialogs and widgets out of the first load (main JS 838 to 536 KB)

No review had reported any of it: the code looked right, and only the delivered page showed it.

## Images

- **Every `<img>` has `width` and `height`** (the ratio of the file; CSS may still scale it). Uploaded images need
  their dimensions from the API, because the browser cannot reserve space for a size it does not know.
- **Uploaded and other large images come with `srcset` and `sizes`** in a width near the one they are shown in. The API
  delivers the widths: `generating-nest-servers` → `reference/image-variants.md`. An original upload in a card or
  hero is the most expensive mistake on this list.
- **Exactly one image per page is prioritised:** the largest one visible without scrolling gets
  `fetchpriority="high"` and no `loading="lazy"`.
- **Everything below the first screen gets `loading="lazy"`.** Other images in the first screen get neither attribute.
- `<NuxtImg>` (only where `@nuxt/image` is installed) is for the app's own files, not for files the API serves: those
  answered 404 after a client-side page change.
- Markers positioned over an image need its fixed height from the start, otherwise they jump.

```vue
<template>
  <!-- the one prioritised image -->
  <img
    :src="`${url}?w=1280`"
    :srcset="[640, 960, 1280, 1920].map((w) => `${url}?w=${w} ${w}w`).join(', ')"
    sizes="100vw"
    :width="image.width"
    :height="image.height"
    fetchpriority="high"
    alt="Team at the workshop"
  />

  <!-- below the first screen -->
  <img src="/office.webp" width="640" height="360" loading="lazy" alt="Our office" />
</template>
```

## Compression

HTML, JS and CSS leave the server with `Content-Encoding: br` or `gzip`. Traefik does not compress unless somebody
configures it, and Nitro does not either by default. Compress in the app, not in the proxy: the proxy cannot tell a
public page from a signed-in one (BREACH, below).

**Look first whether the project already has it:**

- Nuxt: `@lenne.tech/nuxt-extensions` does both when it has the option `htmlCompression`
  (`grep -rl htmlCompression node_modules/@lenne.tech/nuxt-extensions/dist app/core`). A project that lacks it updates
  the package instead of building its own.
- Angular: `src/server/compression.ts` of ng-base-starter; an older app takes it over with the starter's migration guide.

**Name your own private pages.** `/app`, `/admin`, `/auth`, a session cookie and a token in the query are left out
automatically. A public address that shows personal data or carries a secret in its **path** (`/invite/<token>`) is not
recognised: add it to `ltExtensions.htmlCompression.excludePaths` (Nuxt) or `isPublicHtmlRequest()` (Angular).

**Without either:** built files through `nitro: { compressPublicAssets: { brotli: true, gzip: true } }`, once at build
time; HTML in a Nitro plugin. Rules for a plugin of your own, each learned from a defect:

- **Never compress a page that carries a secret (BREACH).** The size of a compressed answer reveals whether a guessed
  text occurs in it. Left out are requests with a session cookie, the areas behind and around the login (`/app`, `/admin`,
  `/auth`) and every page opened through a link with a token.
- Leave out `/__nuxt_error`: Nitro passes that body on as text, which destroys compressed bytes and shows an empty
  error page.
- Parse `Accept-Encoding`, do not search it: `br;q=0` refuses Brotli.
- Set `Vary: Accept-Encoding` on every page the plugin may compress, also when this answer goes out uncompressed.
- Brotli quality 5 at request time (the default 11 is for build time), asynchronous, and uncompressed on any error.
- Compress in Nitro's `beforeResponse` hook, not in `render:response`: a cached route (`swr`, `isr`) renders there
  without the visitor's headers and stores the body as JSON.

## JavaScript

- **A large dialog on a public page is imported on demand**, not at the top of the file, and preloaded once the page is
  idle. On-demand loading needs three things a static import does not: a lock against a second click (otherwise a slow
  line opens several dialogs), a loading state on the button, and a message when loading fails. Pattern:
  [modals.md](./modals.md#large-modals-on-public-pages).
- **A third-party module can land in every bundle even when it is switched off.** Look at the built output, not at the
  option.

## Accessibility and SEO audits

Lighthouse rates these audits all or nothing, so one weak text costs several points:

- Text contrast at least 4.5:1, placeholders included. Nuxt UI's `dimmed` was at 3.7:1, `text-muted` at 5.9:1.
- Headings without a gap (`h1`, `h2`, `h3`), also in HTML that editors maintain.
- Click targets at least 24 px, or enough space around them.
- A meta description on every public page.
- An unknown address answers 404: [nuxt.md → Unknown addresses](./nuxt.md#unknown-addresses).

## Measuring

```bash
# <plugin root>: three directories above the one this file is in
node "<plugin root>/scripts/check-page-speed.mjs" <url>...                  # compression, image attributes
node "<plugin root>/scripts/check-page-speed.mjs" <url>... --lighthouse     # plus three runs, mobile and desktop
```

It names uncompressed HTML, JS and CSS as findings (the HTML of `/app`, `/admin`, `/auth` and of an
address with a secret in the query excepted, where uncompressed is right; a page you exclude yourself is reported and
stays as it is) and image problems as notices, and exits 0 (clean), 1 (finding) or 3
(not everything could be checked, which is never a pass).

- **Only the production build or a deployed stage.** A dev server delivers unbundled, uncompressed modules; the script
  refuses it. That includes `lt dev up`.
- **Limits make it a gate:** `--min-mobile`, `--min-desktop`, `--min-accessibility` and `--max-kb` (everything the page
  transfers) turn a worse result into a finding. The KB limit notices a growing bundle that the score still forgives.
- **With real content.** A page without its images measures nothing.
- **Three runs, the median counts.** One run of three on the same build scored 62 next to 97 and 97 (2026-12-27).
- **A good local score proves no compression.** The same day both starters scored 97 and 100 on mobile while HTML, JS and
  CSS went out uncompressed: a local connection hides the size. The two checks answer different questions.
- `lighthouse_audit` of the Chrome DevTools MCP returns accessibility, SEO, best practices and agentic browsing, but
  **no performance**.
- PageSpeed Insights reaches only public addresses, not a stage behind a login.

Build and start it next to a running stack, in directories and on a port of its own:

```bash
cd projects/app                          # the app root
export NUXT_PUBLIC_APP_ENV=production NUXT_SITE_ENV=production NUXT_BUILD_DIR=.nuxt-speed NITRO_OUTPUT_DIR=.output-speed NG_OUTPUT_DIR=.output-speed
pnpm run build
# in the background (run_in_background: true); stop exactly this process afterwards, then remove both directories
NODE_ENV=production NITRO_PORT=3901 NUXT_API_URL=<API URL> NUXT_PUBLIC_API_URL=<API URL> \
  NUXT_PUBLIC_SITE_URL=http://localhost:3901 node .output-speed/server/index.mjs
```

- **Both `production` values belong to the build.** A local `.env` says `local` and `development`: the build then sends
  `noindex`, which costs about 30 SEO points, and contains the bug reporter: 403 instead of 341 KB on the starter's start page (2026-12-27). A `.output` that `check` left
  behind has the same flaw, so it is good for the compression check only.
- An API under `https://api.<slug>.localhost` needs `NODE_EXTRA_CA_CERTS` from `<repo-root>/.lt-dev/.env`, otherwise the
  page renders without API content.
- Angular: `PORT` instead of `NITRO_PORT`, `NG_API_URL`, `NG_PUBLIC_API_URL`, `NG_PUBLIC_SITE_URL`, and
  `NG_PUBLIC_APP_ENV=production` at start.
- The SEO score is low on purpose where a page is `noindex`: `/auth/*` and every stage but production.
