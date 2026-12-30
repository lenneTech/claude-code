#!/usr/bin/env node
// check-page-speed.mjs
//
// Checks how a built web app is really delivered, and measures it with Lighthouse on request. Reading the code does not
// answer either question: whether HTML, JS and CSS leave the server compressed depends on the build config, a server
// plugin and every proxy in between.
//
// Delivery (always):
//   findings  HTML, JS or CSS of at least 1 KB without `Content-Encoding`
//             (HTML of /app, /admin, /auth and of an address with a secret in the query is left out: compressing it is
//             the mistake there, see BREACH below)
//   notices   HTML of those pages that is compressed, images without width/height, heavy images without srcset, more than one image with fetchpriority="high",
//             an image that is prioritised and lazy at once, a compressed answer without `Vary: Accept-Encoding`
//   JS and CSS count when they are same-origin and named in the HTML. Requests carry no cookie, so this is the page an
//   anonymous visitor gets.
//
// Lighthouse (--lighthouse): every page `--runs` times (default 3), mobile and desktop, one after the other. The result
// is the run with the median performance score. `--min-mobile`, `--min-desktop`, `--min-accessibility` and `--max-kb` turn
// a worse result into a finding. `--max-kb` also notices a growing bundle that the score still forgives.
//
// Before and after (--compare <file>): <file> is the `--lighthouse --json` output for the state before the change. A page
// counts as worse by more than 5 points, by more than 10 % KB, or by any accessibility point; the finding names the audits
// that fail only now. Pages match by path, because the two builds run on different ports. A page without an earlier value
// is held against fixed limits instead (mobile 90, desktop 95, accessibility 100).
//
// A dev server is refused: it serves unbundled, uncompressed modules, so every number from it is wrong.
//
// Exit codes: 0 no finding · 1 finding · 3 a page could not be checked (unreachable, no HTML, dev server, Lighthouse
// failed) or a usage error. 3 wins over 1, because the result is incomplete then.
//
// Dependency-free (Node >= 20; Lighthouse itself comes through npx, needs Node >= 22.19 and an installed Chrome).
// Pure functions are exported for check-page-speed.test.mjs.

import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';

export const EXIT = { FINDING: 1, INCOMPLETE: 3, OK: 0 };

/**
 * Pinned: another version scores differently, which would read as a change of the page. Compared on one live page
 * (2026-12-27): 13.8.0 gave the same 100 as PageSpeed Insights, 12.8.2 gave 91.
 */
const LIGHTHOUSE = 'lighthouse@13.8.0';

/** Limits for a page without an earlier value, and how much worse than the earlier value is worse */
const LIMITS = { accessibility: 100, desktop: 95, mobile: 90 };
const WORSE_POINTS = 5;
const WORSE_BYTES = 0.1;

const MIN_BYTES = 1024;
const HEAVY_IMAGE_BYTES = 200 * 1024;
const MAX_ASSETS = 60;
const MAX_IMAGES = 30;
const MAX_BODY_BYTES = 30 * 1024 * 1024;
const MAX_REDIRECTS = 5;
const TIMEOUT_MS = 20000;

const HELP = `check-page-speed.mjs: is a built web app delivered compressed, and how fast is it?

Usage: node check-page-speed.mjs <url>... [--lighthouse] [--runs <n>] [--min-mobile <score>] [--min-desktop <score>]
       [--min-accessibility <score>] [--max-kb <n>] [--compare <file>] [--json]

  <url>            page of the production build or of a deployed stage, never of a dev server
  --lighthouse     also measure with Lighthouse, mobile and desktop
  --runs           Lighthouse runs per page and device, the median counts (default 3)
  --min-mobile     lowest accepted Lighthouse performance score, 0-100 (implies --lighthouse)
  --min-desktop    the same for desktop
  --min-accessibility  lowest accepted accessibility score, on both devices (implies --lighthouse)
  --max-kb         most KB a page may transfer in total, images and fonts included (implies --lighthouse)
  --compare        --lighthouse --json output of the state before the change: worse is a finding (implies --lighthouse)
  --json           machine-readable output

Exit codes: 0 no finding, 1 finding, 3 not everything could be checked.`;

export function parseArgs(argv) {
  const args = { compare: null, json: false, lighthouse: false, maxKb: null, minAccessibility: null, minDesktop: null, minMobile: null, runs: 3, urls: [] };
  const number = (name, value, min, max) => {
    const parsed = Number(value);
    if (value === undefined || value === '' || !Number.isInteger(parsed) || parsed < min || parsed > max) {
      throw new Error(`${name} needs a whole number from ${min} to ${max}`);
    }
    return parsed;
  };
  for (let i = 0; i < argv.length; i++) {
    const [name, inline] = argv[i].startsWith('--') ? argv[i].split(/=(.*)/s) : [argv[i]];
    const value = () => inline ?? argv[++i];
    if (name === '--help' || name === '-h') args.help = true;
    else if (name === '--json') args.json = true;
    else if (name === '--lighthouse') args.lighthouse = true;
    else if (name === '--compare') {
      args.compare = value();
      if (!args.compare) throw new Error('--compare needs a file');
    } else if (name === '--runs') args.runs = number(name, value(), 1, 15);
    else if (name === '--min-mobile') args.minMobile = number(name, value(), 0, 100);
    else if (name === '--min-desktop') args.minDesktop = number(name, value(), 0, 100);
    else if (name === '--min-accessibility') args.minAccessibility = number(name, value(), 0, 100);
    else if (name === '--max-kb') args.maxKb = number(name, value(), 1, 1_000_000);
    else if (name.startsWith('-')) throw new Error(`unknown option ${name}`);
    else {
      const url = URL.canParse(name) ? new URL(name) : null;
      if (!url || !/^https?:$/.test(url.protocol)) throw new Error(`not an http(s) address: ${name}`);
      args.urls.push(url.href);
    }
  }
  if (args.compare !== null || [args.maxKb, args.minAccessibility, args.minDesktop, args.minMobile].some((limit) => limit !== null)) args.lighthouse = true;
  if (!args.help && args.urls.length === 0) throw new Error('no address given');
  return args;
}

/** Local addresses run behind Caddy's own CA, which Node does not know */
export function isLocal(url) {
  const { hostname } = new URL(url);
  return hostname === 'localhost' || hostname.endsWith('.localhost') || hostname === '127.0.0.1' || hostname === '[::1]';
}

/** GET without decompression, so the answer is what goes over the wire */
function request(url) {
  return new Promise((done, fail) => {
    const client = url.startsWith('https:') ? https : http;
    const headers = { accept: '*/*', 'accept-encoding': 'br, gzip', 'user-agent': 'Mozilla/5.0 (check-page-speed)' };
    const options = { headers, rejectUnauthorized: !isLocal(url), signal: AbortSignal.timeout(TIMEOUT_MS) };
    const req = client.get(url, options, (res) => {
      const chunks = [];
      let bytes = 0;
      res.on('data', (chunk) => {
        bytes += chunk.length;
        if (bytes > MAX_BODY_BYTES) req.destroy(new Error('answer larger than 30 MB'));
        else chunks.push(chunk);
      });
      res.on('end', () => done({ body: Buffer.concat(chunks), headers: res.headers, status: res.statusCode, url }));
      res.on('error', fail);
    });
    req.on('error', fail);
  });
}

async function follow(url) {
  let current = url;
  for (let i = 0; i <= MAX_REDIRECTS; i++) {
    const answer = await request(current);
    if (answer.status < 300 || answer.status > 399 || !answer.headers.location) return answer;
    current = new URL(answer.headers.location, current).href;
  }
  throw new Error(`more than ${MAX_REDIRECTS} redirects`);
}

async function decode(answer) {
  const encoding = answer.headers['content-encoding'];
  if (!encoding) return answer.body.toString('utf8');
  const zlib = await import('node:zlib');
  if (encoding === 'br') return zlib.brotliDecompressSync(answer.body).toString('utf8');
  if (encoding === 'gzip') return zlib.gunzipSync(answer.body).toString('utf8');
  throw new Error(`unexpected Content-Encoding: ${encoding}`);
}

/** Attributes of every `<name …>` tag, names in lower case, a bare attribute as an empty string */
export function tags(html, name) {
  const found = [];
  const tag = new RegExp(`<${name}\\b((?:[^>"']|"[^"]*"|'[^']*')*)>`, 'gi');
  for (const [, source] of html.matchAll(tag)) {
    const attributes = {};
    for (const match of source.matchAll(/([^\s"'=<>/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/g)) {
      const value = match[2] ?? match[3] ?? match[4] ?? '';
      attributes[match[1].toLowerCase()] ??= value.replaceAll('&amp;', '&');
    }
    found.push(attributes);
  }
  return found;
}

const withoutComments = (html) => html.replace(/<!--.*?-->/gs, '');

/** Vite serves its client under this path, in Nuxt and in Angular */
export const isDevServer = (html) => html.includes('/@vite/client');

/** What relative addresses resolve against: the first <base href>, which every Angular page has, else the page itself */
function baseUrl(page, pageUrl) {
  const base = tags(page, 'base').find((candidate) => candidate.href !== undefined)?.href;
  return base !== undefined && URL.canParse(base, pageUrl) ? new URL(base, pageUrl).href : pageUrl;
}

/** Same-origin JS and CSS the HTML names */
export function assetUrls(html, pageUrl) {
  const page = withoutComments(html);
  const candidates = tags(page, 'script').map((script) => script.src);
  for (const link of tags(page, 'link')) {
    const rel = (link.rel ?? '').toLowerCase().split(/\s+/);
    const preloadsCode = rel.includes('preload') && ['script', 'style'].includes(link.as);
    if (rel.includes('stylesheet') || rel.includes('modulepreload') || preloadsCode) candidates.push(link.href);
  }
  const origin = new URL(pageUrl).origin;
  const base = baseUrl(page, pageUrl);
  const urls = candidates
    .filter((candidate) => candidate && URL.canParse(candidate, base))
    .map((candidate) => new URL(candidate, base))
    .filter((url) => url.origin === origin)
    .map((url) => url.href.replace(/#.*$/, ''));
  return [...new Set(urls)];
}

const kb = (bytes) => `${Math.round(bytes / 1024)} KB`;

/** One finding for all answers of a kind that are worth compressing and arrive uncompressed, else null */
export function compressionFinding(kind, answers) {
  const plain = answers.filter(({ body, headers }) => !headers['content-encoding'] && body.length >= MIN_BYTES);
  if (plain.length === 0) return null;
  const sum = (size) => plain.reduce((total, answer) => total + size(answer.body), 0);
  const [largest] = plain.toSorted((a, b) => b.body.length - a.body.length);
  const files = answers.length > 1 ? ` in ${plain.length} of ${answers.length} files, the largest` : '';
  return `${kind} is not compressed: ${kb(sum((body) => body.length))}, with gzip ${kb(sum((body) => gzipSync(body).length))}${files} (${largest.url})`;
}

/**
 * Areas behind or around the login. The size of a compressed page reveals whether a guessed text occurs in it (BREACH),
 * so these pages are right to be uncompressed, and a compressed one deserves a look. Also behind a language prefix, and
 * any page opened with a secret in the query.
 */
export function isPrivateArea(url) {
  const { pathname, searchParams } = new URL(url);
  if (/^(?:\/[a-z]{2}(?:-[a-z]{2})?)?\/(?:admin|app|auth)(?:\/|$)/i.test(pathname)) return true;
  return [...searchParams.keys()].some((name) => /token|code|key|secret|password|signature|otp/i.test(name));
}

export function varyNotice({ headers, url }) {
  if (!headers['content-encoding']) return null;
  const vary = (headers.vary ?? '').toLowerCase().split(',').map((field) => field.trim());
  if (vary.includes('accept-encoding') || vary.includes('*')) return null;
  return `compressed without "Vary: Accept-Encoding", a shared cache may mix up the versions (${url})`;
}

export function imageNotices(html) {
  const images = tags(withoutComments(html), 'img');
  const name = (image) => (image.src ?? '(no src)').slice(0, 120);
  const notices = [];
  // An image with alt="" and no size may be a tracking pixel or an icon sized by CSS, so this stays a notice.
  for (const image of images.filter((candidate) => !candidate.width || !candidate.height)) {
    notices.push(`image without width and height, the layout may shift (${name(image)})`);
  }
  const prioritised = images.filter((image) => image.fetchpriority === 'high');
  if (prioritised.length > 1) notices.push(`${prioritised.length} images with fetchpriority="high", only one can come first`);
  for (const image of prioritised.filter((candidate) => candidate.loading === 'lazy')) {
    notices.push(`image is prioritised and lazy at once (${name(image)})`);
  }
  return notices;
}

async function heavyImageNotices(html, pageUrl) {
  const base = baseUrl(withoutComments(html), pageUrl);
  const sources = tags(withoutComments(html), 'img')
    .filter((image) => !image.srcset && image.src && !image.src.startsWith('data:') && URL.canParse(image.src, base))
    .map((image) => new URL(image.src, base).href)
    .filter((url) => /^https?:/.test(url));
  const notices = [];
  for (const url of [...new Set(sources)].slice(0, MAX_IMAGES)) {
    try {
      const { body } = await follow(url);
      if (body.length > HEAVY_IMAGE_BYTES) notices.push(`image of ${kb(body.length)} without srcset (${url})`);
    } catch (error) {
      notices.push(`image could not be loaded: ${error.message} (${url})`);
    }
  }
  return notices;
}

export async function checkDelivery(url) {
  const page = { errors: [], findings: [], notices: [], transferred: { assets: 0, html: 0 }, url };
  try {
    const answer = await follow(url);
    page.finalUrl = answer.url;
    page.status = answer.status;
    if (answer.status >= 400) throw new Error(`HTTP ${answer.status}`);
    if (!(answer.headers['content-type'] ?? '').includes('text/html')) throw new Error('the answer is not HTML');
    const html = await decode(answer);
    if (isDevServer(html)) throw new Error('this is a dev server, check the production build instead');

    page.transferred.html = answer.body.length;
    if (!isPrivateArea(answer.url)) page.findings.push(compressionFinding('HTML', [answer]));
    else if (answer.headers['content-encoding']) {
      page.notices.push(`HTML of a login area or of an address with a secret is compressed, check that no page with a session or a token is (BREACH) (${answer.url})`);
    }
    page.notices.push(varyNotice(answer));

    const assets = assetUrls(html, answer.url);
    page.assets = assets.length;
    const code = { CSS: [], JS: [] };
    if (assets.length > MAX_ASSETS) page.notices.push(`only the first ${MAX_ASSETS} of ${assets.length} JS and CSS files were checked`);
    for (const assetUrl of assets.slice(0, MAX_ASSETS)) {
      const asset = await follow(assetUrl);
      if (asset.status >= 400) {
        page.errors.push(`HTTP ${asset.status} for ${assetUrl}`);
        continue;
      }
      page.transferred.assets += asset.body.length;
      code[/css/.test(asset.headers['content-type'] ?? '') ? 'CSS' : 'JS'].push(asset);
      page.notices.push(varyNotice(asset));
    }
    for (const [kind, answers] of Object.entries(code)) page.findings.push(compressionFinding(kind, answers));
    page.notices.push(...imageNotices(html), ...(await heavyImageNotices(html, answer.url)));
  } catch (error) {
    page.errors.push(error.message || String(error));
  }
  page.findings = page.findings.filter(Boolean);
  page.notices = page.notices.filter(Boolean);
  return page;
}

/** The run with the median score; with an even number the lower of the two middle ones */
export function medianRun(runs) {
  return runs.toSorted((a, b) => a.score - b.score)[Math.floor((runs.length - 1) / 2)];
}

export function readLighthouse(report) {
  if (report.runtimeError?.code) throw new Error(`Lighthouse: ${report.runtimeError.message || report.runtimeError.code}`);
  const score = (name) => {
    const value = report.categories?.[name]?.score;
    return typeof value === 'number' ? Math.round(value * 100) : null;
  };
  if (score('performance') === null) throw new Error('Lighthouse returned no performance score');
  const metric = (name) => report.audits?.[name]?.numericValue ?? null;
  const failing = ['performance', 'accessibility'].flatMap((name) =>
    (report.categories?.[name]?.auditRefs ?? [])
      .filter(({ group, id }) => group !== 'metrics' && typeof report.audits?.[id]?.score === 'number' && report.audits[id].score < 0.9)
      .map(({ id }) => id),
  );
  return {
    accessibility: score('accessibility'),
    bestPractices: score('best-practices'),
    bytes: metric('total-byte-weight'),
    cls: metric('cumulative-layout-shift'),
    failing: [...new Set(failing)].sort(),
    fcp: metric('first-contentful-paint'),
    lcp: metric('largest-contentful-paint'),
    score: score('performance'),
    seo: score('seo'),
    tbt: metric('total-blocking-time'),
  };
}

/**
 * Command and arguments that start npx without a shell. On Windows npx is a .cmd file, which only a shell can start, and
 * cmd.exe expands %NAME% even inside quotes: an address from a redirect could read the environment or run a command.
 */
export function npxCall(args, platform = process.platform, node = process.execPath, exists = existsSync) {
  if (platform !== 'win32') return ['npx', args];
  const cli = join(dirname(node), 'node_modules', 'npm', 'bin', 'npx-cli.js');
  if (!exists(cli)) throw new Error(`Lighthouse needs npm next to node, npx-cli.js is missing: ${cli}`);
  return [node, [cli, ...args]];
}

function runLighthouse(url, device) {
  // An empty directory of its own: npx reads the `.npmrc` of the directory it runs in, and the project's is not ours.
  const dir = mkdtempSync(join(tmpdir(), 'page-speed-'));
  try {
    const report = join(dir, 'report.json');
    const chrome = ['--headless=new', ...(isLocal(url) ? ['--ignore-certificate-errors'] : [])].join(' ');
    const args = ['--yes', LIGHTHOUSE, url, '--output=json', `--output-path=${report}`, '--quiet', `--chrome-flags=${chrome}`];
    args.push('--only-categories=performance,accessibility,best-practices,seo');
    if (device === 'desktop') args.push('--preset=desktop');
    const result = spawnSync(...npxCall(args), { cwd: dir, encoding: 'utf8', timeout: 180000 });
    if (result.error) throw result.error;
    if (result.status !== 0) throw new Error(`Lighthouse failed: ${(result.stderr || result.stdout).trim().slice(-400)}`);
    return readLighthouse(JSON.parse(readFileSync(report, 'utf8')));
  } finally {
    rmSync(dir, { force: true, maxRetries: 3, recursive: true });
  }
}

export function measure(page, { maxKb = null, minAccessibility = null, minDesktop, minMobile, runs }, run = runLighthouse) {
  page.lighthouse = {};
  page.lighthouseVersion = LIGHTHOUSE;
  for (const [device, minimum] of [['mobile', minMobile], ['desktop', minDesktop]]) {
    try {
      const results = Array.from({ length: runs }, () => run(page.finalUrl, device));
      const median = { ...medianRun(results), scores: results.map((result) => result.score) };
      page.lighthouse[device] = median;
      if (minimum !== null && median.score < minimum) {
        page.findings.push(`Lighthouse performance ${device} ${median.score}, at least ${minimum} expected`);
      }
      // A value Lighthouse did not return never passes a limit
      if (minAccessibility !== null && !(median.accessibility !== null && median.accessibility >= minAccessibility)) {
        page.findings.push(`Lighthouse accessibility ${device} ${median.accessibility}, at least ${minAccessibility} expected`);
      }
      if (maxKb !== null && !(median.bytes !== null && median.bytes <= maxKb * 1024)) {
        page.findings.push(`${median.bytes === null ? '?' : kb(median.bytes)} transferred ${device}, at most ${maxKb} KB expected`);
      }
    } catch (error) {
      page.errors.push(`${device}: ${error.message}`);
    }
  }
}

const pathOf = (url) => {
  const { pathname, search } = new URL(url);
  return pathname + search;
};

export function readBaseline(file) {
  const pages = JSON.parse(readFileSync(file, 'utf8'));
  if (!Array.isArray(pages) || !pages.some((page) => page?.lighthouse)) throw new Error(`no --lighthouse --json output: ${file}`);
  return pages;
}

/** Turns what got worse since `baseline` into findings, and says what the page was compared with */
export function compare(page, baseline) {
  const before = baseline.find((entry) => typeof entry?.url === 'string' && URL.canParse(entry.url) && pathOf(entry.url) === pathOf(page.url));
  if (before?.lighthouse && before.lighthouseVersion !== LIGHTHOUSE) {
    page.errors.push(`earlier values come from ${before.lighthouseVersion ?? 'an unknown Lighthouse version'}, not ${LIGHTHOUSE}: measure that state again`);
    return;
  }
  // A page that redirected elsewhere before (login, 404 page) is another page
  const samePage = before?.finalUrl && page.finalUrl && pathOf(before.finalUrl) === pathOf(page.finalUrl);
  for (const [device, now] of Object.entries(page.lighthouse ?? {})) {
    const was = samePage ? before.lighthouse?.[device] : undefined;
    if (!was) {
      page.notices.push(`${device}: no earlier value, held against the limits ${LIMITS[device]} and ${LIMITS.accessibility}`);
      if (now.score < LIMITS[device]) page.findings.push(`Lighthouse performance ${device} ${now.score}, at least ${LIMITS[device]} expected`);
      if (!(now.accessibility >= LIMITS.accessibility)) {
        page.findings.push(`Lighthouse accessibility ${device} ${now.accessibility}, at least ${LIMITS.accessibility} expected`);
      }
      continue;
    }
    const worse = [];
    if (was.score - now.score > WORSE_POINTS) worse.push(`performance ${was.score} -> ${now.score}`);
    if (was.accessibility !== null && !(now.accessibility >= was.accessibility)) worse.push(`accessibility ${was.accessibility} -> ${now.accessibility}`);
    if (was.bytes !== null && !(now.bytes !== null && now.bytes <= was.bytes * (1 + WORSE_BYTES))) {
      worse.push(`transferred ${kb(was.bytes)} -> ${now.bytes === null ? '?' : kb(now.bytes)}`);
    }
    if (worse.length === 0) {
      page.notices.push(`${device}: not worse than before (performance ${was.score} -> ${now.score}, ${kb(was.bytes ?? 0)} -> ${kb(now.bytes ?? 0)})`);
      continue;
    }
    const audits = (now.failing ?? []).filter((id) => !(was.failing ?? []).includes(id));
    page.findings.push(`worse than before, ${device}: ${worse.join(', ')}${audits.length > 0 ? `; failing only now: ${audits.join(', ')}` : ''}`);
  }
}

export function exitCodeOf(pages) {
  if (pages.some((page) => page.errors.length > 0)) return EXIT.INCOMPLETE;
  return pages.some((page) => page.findings.length > 0) ? EXIT.FINDING : EXIT.OK;
}

export function formatReport(pages) {
  const lines = [];
  for (const page of pages) {
    const target = page.finalUrl && page.finalUrl !== page.url ? ` -> ${page.finalUrl}` : '';
    lines.push(`${page.url}${target}`);
    if (page.assets !== undefined) {
      lines.push(`  transferred  HTML ${kb(page.transferred.html)}, ${page.assets} JS/CSS files ${kb(page.transferred.assets)}`);
    }
    for (const [device, result] of Object.entries(page.lighthouse ?? {})) {
      const seconds = (value) => (value === null ? '?' : `${(value / 1000).toFixed(1)} s`);
      const values = [
        `performance ${result.score} (runs ${result.scores.join(', ')})`,
        `LCP ${seconds(result.lcp)}`,
        `CLS ${result.cls === null ? '?' : result.cls.toFixed(2)}`,
        `TBT ${result.tbt === null ? '?' : Math.round(result.tbt)} ms`,
        `FCP ${seconds(result.fcp)}`,
        `${result.bytes === null ? '?' : kb(result.bytes)} in total`,
        `accessibility ${result.accessibility}`,
        `best practices ${result.bestPractices}`,
        `SEO ${result.seo}`,
      ];
      lines.push(`  ${device.padEnd(11)}  ${values.join(' · ')}`);
    }
    for (const error of page.errors) lines.push(`  NOT CHECKED  ${error}`);
    for (const finding of page.findings) lines.push(`  FINDING      ${finding}`);
    for (const notice of page.notices) lines.push(`  notice       ${notice}`);
    if (page.errors.length + page.findings.length === 0) lines.push('  ok           everything that should be compressed is');
  }
  return lines.join('\n');
}

export async function main(argv) {
  let args;
  let baseline = null;
  try {
    args = parseArgs(argv);
    if (args.compare) baseline = readBaseline(args.compare);
  } catch (error) {
    console.error(`${error.message}\n\n${HELP}`);
    return EXIT.INCOMPLETE;
  }
  if (args.help) {
    console.log(HELP);
    return EXIT.OK;
  }
  const pages = [];
  for (const url of args.urls) {
    const page = await checkDelivery(url);
    if (args.lighthouse && page.errors.length === 0) measure(page, args);
    if (baseline && page.lighthouse) compare(page, baseline);
    pages.push(page);
  }
  console.log(args.json ? JSON.stringify(pages, null, 2) : formatReport(pages));
  return exitCodeOf(pages);
}

// Real path: behind a link the two would differ, and the script would check nothing and exit 0
const invokedDirectly = process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url);
if (invokedDirectly) main(process.argv.slice(2)).then((code) => process.exit(code));
