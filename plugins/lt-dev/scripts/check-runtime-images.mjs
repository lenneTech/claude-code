#!/usr/bin/env node
// check-runtime-images.mjs
//
// Finds the JavaScript runtime every container image of a repository really runs,
// and checks it against the runtime's security releases. It answers what neither
// `pnpm audit` nor an image scanner such as Trivy sees: the Node.js, Bun or Deno
// binary carries its own copies of libraries (Brotli, llhttp, OpenSSL …), and a
// pinned digest hides which version that binary is.
//
//   1. collect image references from Dockerfiles (FROM), compose files and CI
//      configs (image:, GitLab services:), in the working tree and optionally in
//      other long-lived branches
//   2. resolve each reference at its registry (tag or digest -> image config) and
//      read the runtime version from the config (NODE_VERSION, BUN_VERSION,
//      DENO_VERSION, the OCI version label); third-party apps built on a Node image
//      (n8n, directus …) carry NODE_VERSION too
//   3. compare Node.js with https://nodejs.org/dist/index.json (security releases)
//      and https://raw.githubusercontent.com/nodejs/Release/main/schedule.json (end
//      of life), Bun with the security releases listed below, and every runtime with
//      the known-exploited advisories listed below
//   4. check `engines.node` ranges against the security minimum of each line
//
// Levels: urgent (a deployed runtime misses a fix for a known-exploited CVE, or its
// line is end of life) · action (a deployed runtime misses a security release, or a
// deployed image floats on a tag) · info (build stages, CI images, pins without a
// readable version, engines ranges) · ok.
//
// Exit codes: 0 everything read, nothing above info · 1 action · 2 urgent · 3 a deployed
// image or a branch could not be read (and nothing is action or urgent), the release data
// was unavailable, or a usage error.
//
// Dependency-free (Node >= 20). Pure functions are exported for
// check-runtime-images.test.mjs; the CLI runs only when this file is executed
// directly.

import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, statSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

export const EXIT = { ERROR: 3, OK: 0, URGENT: 2, WARN: 1 };
const LEVEL_RANK = { info: 1, ok: 0, action: 2, urgent: 3 };

const NODE_INDEX_URL = 'https://nodejs.org/dist/index.json';
const NODE_SCHEDULE_URL = 'https://raw.githubusercontent.com/nodejs/Release/main/schedule.json';
const FETCH_TIMEOUT_MS = 20000;

/**
 * Runtime CVEs on the CISA list of known exploited vulnerabilities
 * (https://www.cisa.gov/known-exploited-vulnerabilities-catalog), with the first
 * fixed version per runtime line. A runtime below the fix is urgent wherever it is
 * deployed. A line without an entry in `node` that is end of life never received
 * the fix. Add an entry when a runtime CVE joins the catalog; without one the
 * runtime is still reported, one level lower, through the security releases.
 */
export const KNOWN_EXPLOITED = [
  {
    bun: '1.4.4',
    cve: 'CVE-2026-111497',
    exposure:
      'An HTTP server that decompresses request bodies sent with `Content-Encoding: br` before any guard runs: ' +
      'Express 5 / body-parser 2.x does so by default (`zlib.createBrotliDecompress()`), and with it every NestJS API ' +
      'on Express 5, @lenne.tech/nest-server included, unless the body parser sets `inflate: false`. Express 4 / ' +
      'body-parser 1.x answers 415. Any other code that feeds untrusted data to node:zlib Brotli is reachable the same way.',
    kevAdded: '2026-10-27',
    node: { 22: '22.23.4', 24: '24.22.1', 26: '26.12.1' },
    source: 'https://nodejs.org/en/blog/vulnerability/october-2026-security-releases',
    title: 'Brotli decoder out-of-bounds write, remote code execution',
  },
];

/**
 * Bun publishes no machine-readable security flag, so its security releases are
 * listed here from the release notes. Newest last.
 */
export const BUN_SECURITY_RELEASES = [
  {
    date: '2026-10-22',
    note: 'TLS, HTTP/1.1, HTTP/2, HTTP/3, WebSocket, Brotli, database clients, package manager',
    source: 'https://bun.com/blog/bun-v1.4.4',
    version: '1.4.4',
  },
];

/** Images that never carry a JavaScript runtime; skipped to spare registry requests. */
export const NON_RUNTIME_IMAGES = new Set([
  'library/alpine',
  'library/busybox',
  'library/caddy',
  'library/debian',
  'library/docker',
  'library/elasticsearch',
  'library/httpd',
  'library/mariadb',
  'library/mongo',
  'library/mysql',
  'library/nginx',
  'library/postgres',
  'library/rabbitmq',
  'library/redis',
  'library/traefik',
  'library/ubuntu',
  'axllent/mailpit',
  'mailhog/mailhog',
  'minio/minio',
  'valkey/valkey',
]);

const LONG_LIVED_BRANCHES = ['main', 'master', 'productive', 'production', 'test', 'develop', 'dev'];
const SKIP_DIRS = new Set([
  '.cache',
  '.git',
  '.next',
  '.nuxt',
  '.output',
  '.pnpm-store',
  '.turbo',
  'build',
  'coverage',
  'dist',
  'node_modules',
  'tmp',
]);

// ── Arguments ────────────────────────────────────────────────────────────────

export function parseArgs(argv) {
  const args = { allImages: false, branches: false, cache: true, data: null, dir: '.', help: false, json: false, refs: [], registry: true, today: null };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const value = () => {
      const v = argv[++i];
      if (v === undefined) throw new Error(`${a} needs a value`);
      return v;
    };
    if (a === '--dir') args.dir = value();
    else if (a === '--ref') args.refs.push(value());
    else if (a === '--branches') args.branches = true;
    else if (a === '--json') args.json = true;
    else if (a === '--data') args.data = value();
    else if (a === '--no-registry') args.registry = false;
    else if (a === '--all-images') args.allImages = true;
    else if (a === '--no-cache') args.cache = false;
    else if (a === '--today') args.today = value();
    else if (a === '--help' || a === '-h') args.help = true;
    else throw new Error(`unknown argument: ${a}`);
  }
  return args;
}

const HELP = `check-runtime-images.mjs: which JavaScript runtime each image really runs, and is it secure

Usage: node check-runtime-images.mjs [--dir <repo>] [--branches] [--ref <git-ref>]... [--json]

  --dir <path>      repository to check (default: current directory)
  --branches        also check the long-lived branches on origin (${LONG_LIVED_BRANCHES.join(', ')})
  --ref <ref>       also check this git ref (repeatable)
  --json            machine-readable report
  --data <dir>      read index.json and schedule.json from this directory instead of the network
  --no-registry     do not contact registries (versions then come from tags only)
  --all-images      also resolve images known to carry no JavaScript runtime
  --no-cache        neither read nor write the resolution cache (default: ~/.cache/lt-dev/runtime-images.json,
                    or LT_RUNTIME_IMAGES_CACHE; digests are kept for good, tags for six hours)

Registry access is anonymous; when a registry refuses it (Docker Hub: 100 anonymous pulls per hour),
crane, if installed, retries with your own registry login.
  --today <date>    evaluate as of this date (YYYY-MM-DD)

Exit codes: 0 everything read and nothing above info, 1 action, 2 urgent, 3 a deployed image or a
branch could not be read (when nothing is action or urgent), release data unavailable, or bad arguments.`;

// ── Versions ─────────────────────────────────────────────────────────────────

/** `v24.18.0`, `24.18.0-r1`, `1.4.5-alpine` -> [24, 18, 0]; anything else -> null. */
export function parseVersion(text) {
  const m = /^v?(\d+)\.(\d+)\.(\d+)/.exec(String(text ?? '').trim());
  return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null;
}

export function compareVersions(a, b) {
  const x = typeof a === 'string' ? parseVersion(a) : a;
  const y = typeof b === 'string' ? parseVersion(b) : b;
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] - y[i];
  return 0;
}

const fmt = (v) => (Array.isArray(v) ? v.join('.') : String(v));

// ── Image references ─────────────────────────────────────────────────────────

/**
 * Splits an image reference into registry, repository, tag and digest, with Docker
 * Hub's defaults (`node` -> docker.io/library/node). A reference built from an
 * unresolved variable comes back with `unresolvable: true`.
 */
export function parseImageRef(raw) {
  const text = String(raw ?? '').trim().replace(/^["']|["']$/g, '');
  if (!text || /[$]|\{\{/.test(text)) return { raw: text, unresolvable: true };
  if (text.toLowerCase() === 'scratch') return { raw: text, scratch: true };
  let rest = text;
  let digest = null;
  const at = rest.indexOf('@');
  if (at >= 0) {
    digest = rest.slice(at + 1);
    rest = rest.slice(0, at);
  }
  let tag = null;
  const lastSlash = rest.lastIndexOf('/');
  const colon = rest.lastIndexOf(':');
  if (colon > lastSlash) {
    tag = rest.slice(colon + 1);
    rest = rest.slice(0, colon);
  }
  const parts = rest.split('/');
  let registry = 'docker.io';
  if (parts.length > 1 && (/[.:]/.test(parts[0]) || parts[0] === 'localhost')) registry = parts.shift();
  let repository = parts.join('/').toLowerCase();
  if (registry === 'docker.io' && !repository.includes('/')) repository = `library/${repository}`;
  return { digest, raw: text, registry, repository, tag };
}

/** The name a person reads: `node`, `oven/bun`, `ghcr.io/org/app`. */
export function displayName(ref) {
  const repo = ref.repository.replace(/^library\//, '');
  return ref.registry === 'docker.io' ? repo : `${ref.registry}/${ref.repository}`;
}

/** The runtime an image name promises before its config is read. */
export function runtimeByName(ref) {
  if (ref.registry !== 'docker.io') return null;
  if (ref.repository === 'library/node') return 'node';
  if (ref.repository === 'oven/bun') return 'bun';
  if (ref.repository === 'denoland/deno') return 'deno';
  return null;
}

/** A version written in the tag (`24.22.3-alpine` -> 24.22.3, `24-alpine` -> null). */
export function versionInTag(tag) {
  return tag ? parseVersion(tag) : null;
}

/** The variant after the version in a tag: `24-alpine` -> `alpine`, `lts` -> null. */
export function tagVariant(tag) {
  if (!tag) return null;
  const m = /^(?:v?\d+(?:\.\d+){0,2}|lts|latest|current)(?:-(.+))?$/.exec(tag);
  if (m) return m[1] ?? null;
  return null;
}

// ── Extraction ───────────────────────────────────────────────────────────────

/** Joins continuation lines and keeps the number of the line each logical line starts on. */
function logicalLines(text) {
  const out = [];
  const lines = text.split(/\r?\n/);
  let buf = '';
  let start = 0;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (!buf) start = i + 1;
    if (/\\\s*$/.test(line)) {
      buf += line.replace(/\\\s*$/, ' ');
      continue;
    }
    buf += line;
    out.push({ line: start, text: buf });
    buf = '';
  }
  if (buf) out.push({ line: start, text: buf });
  return out;
}

function substitute(value, vars) {
  return value.replace(/\$\{([A-Za-z_][A-Za-z0-9_]*)(?::?-([^}]*))?\}|\$([A-Za-z_][A-Za-z0-9_]*)/g, (all, a, def, b) => {
    const name = a ?? b;
    if (vars[name] !== undefined && vars[name] !== '') return vars[name];
    if (def !== undefined) return def;
    return all;
  });
}

/**
 * Image references of a Dockerfile, one per FROM that pulls an image. The last stage
 * is what the image runs (`runtime`); a stage built on an earlier stage passes that
 * role on to the image the earlier stage pulled. Every other stage is `build`.
 */
export function extractFromDockerfile(text) {
  const vars = {};
  const stages = [];
  for (const { line, text: raw } of logicalLines(text)) {
    const t = raw.trim();
    if (!t || t.startsWith('#')) continue;
    const arg = /^ARG\s+([A-Za-z_][A-Za-z0-9_]*)(?:=(.*))?$/i.exec(t);
    if (arg) {
      if (stages.length === 0 && arg[2] !== undefined) vars[arg[1]] = arg[2].trim().replace(/^["']|["']$/g, '');
      continue;
    }
    const from = /^FROM\s+(?:--\S+\s+)*(\S+)(?:\s+AS\s+(\S+))?/i.exec(t);
    if (!from) continue;
    const image = substitute(from[1], vars);
    const parent = stages.find((s) => s.alias && s.alias === image.toLowerCase());
    stages.push({ alias: from[2]?.toLowerCase() ?? null, image, line, parent: parent ?? null });
  }
  if (stages.length === 0) return [];
  const runtimeStages = new Set();
  let s = stages[stages.length - 1];
  while (s) {
    runtimeStages.add(s);
    s = s.parent;
  }
  return stages
    .filter((st) => !st.parent)
    .map((st) => ({ image: st.image, line: st.line, role: runtimeStages.has(st) ? 'runtime' : 'build' }));
}

/**
 * `image:` keys of a compose file; `${VAR:-default}` takes its default. A service with
 * a `build:` key names the image it builds, whose runtime is its Dockerfile's, so that
 * `image:` is skipped.
 */
export function extractFromCompose(text) {
  const out = [];
  const lines = text.split(/\r?\n/);
  const indentOf = (l) => l.length - l.trimStart().length;
  const hasBuildSibling = (i) => {
    const ind = indentOf(lines[i]);
    const sibling = (j) => lines[j].trim() && !/^\s*#/.test(lines[j]);
    for (let j = i - 1; j >= 0; j--) {
      if (!sibling(j)) continue;
      if (indentOf(lines[j]) < ind) break;
      if (indentOf(lines[j]) === ind && /^\s*build:/.test(lines[j])) return true;
    }
    for (let j = i + 1; j < lines.length; j++) {
      if (!sibling(j)) continue;
      if (indentOf(lines[j]) < ind) break;
      if (indentOf(lines[j]) === ind && /^\s*build:/.test(lines[j])) return true;
    }
    return false;
  };
  lines.forEach((l, i) => {
    const m = /^\s*image:\s*(\S+)/.exec(l);
    if (m && !m[1].startsWith('#') && !hasBuildSibling(i))
      out.push({ image: substitute(m[1].replace(/^["']|["']$/g, ''), {}), line: i + 1, role: 'service' });
  });
  return out;
}

/**
 * Images of a CI config: `image: ref`, an `image:` block with `name: ref`, GitLab
 * `services:` list items and GitHub `container: ref`.
 */
export function extractFromCi(text) {
  const out = [];
  const lines = text.split(/\r?\n/);
  const indentOf = (l) => l.length - l.trimStart().length;
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i];
    if (/^\s*#/.test(l)) continue;
    const single = /^\s*(?:-\s*)?(?:image|container):\s*(['"]?[^\s'"#{][^\s'"#]*['"]?)\s*(?:#.*)?$/.exec(l);
    if (single) {
      out.push({ image: single[1].replace(/^["']|["']$/g, ''), line: i + 1, role: 'ci' });
      continue;
    }
    const block = /^(\s*)(?:-\s*)?(image|container):\s*$/.exec(l);
    if (block) {
      const base = indentOf(l);
      for (let j = i + 1; j < lines.length; j++) {
        if (!lines[j].trim()) continue;
        if (indentOf(lines[j]) <= base) break;
        // GitLab's `image: { name: … }`; a nested `image:` (GitHub `container:`) is a line of its own above.
        const name = /^\s*name:\s*(\S+)/.exec(lines[j]);
        if (name) {
          out.push({ image: name[1].replace(/^["']|["']$/g, ''), line: j + 1, role: 'ci' });
          break;
        }
      }
      continue;
    }
    if (/^\s*services:\s*$/.test(l)) {
      // GitLab lists its services directly below the key; GitHub maps names to blocks whose `image:`
      // the rules above read, and whose deeper lists (`ports:`) hold no images.
      const base = indentOf(l);
      let itemIndent = null;
      for (let j = i + 1; j < lines.length; j++) {
        if (!lines[j].trim() || /^\s*#/.test(lines[j])) continue;
        const ind = indentOf(lines[j]);
        if (ind <= base) break;
        itemIndent ??= ind;
        if (ind !== itemIndent) continue;
        const item = /^\s*-\s*(?:name:\s*)?(['"]?[^\s'"#:][^\s'"#]*['"]?)\s*$/.exec(lines[j]);
        if (item && !item[1].endsWith(':') && !/^\d+(:\d+)*$/.test(item[1]))
          out.push({ image: item[1].replace(/^["']|["']$/g, ''), line: j + 1, role: 'ci' });
      }
    }
  }
  return out;
}

/** Which extractor a path takes, or null for a file that holds no image references. */
export function kindOf(path) {
  const p = path.replace(/\\/g, '/');
  const name = basename(p);
  if (/^(dockerfile|containerfile)(\..+)?$/i.test(name) || /\.(dockerfile|containerfile)$/i.test(name)) return 'dockerfile';
  if (/^(docker-)?compose(\.[\w.-]+)?\.ya?ml$/i.test(name)) return 'compose';
  if (/(^|\/)\.gitlab-ci\.ya?ml$/i.test(p) || /\.gitlab-ci\.ya?ml$/i.test(name)) return 'ci';
  if (/(^|\/)\.gitlab\/.+\.ya?ml$/i.test(p)) return 'ci';
  if (/(^|\/)\.github\/workflows\/[^/]+\.ya?ml$/i.test(p)) return 'ci';
  return null;
}

export function extract(kind, text) {
  if (kind === 'dockerfile') return extractFromDockerfile(text);
  if (kind === 'compose') return extractFromCompose(text);
  if (kind === 'ci') return extractFromCi(text);
  return [];
}

/** A path relative to the repository with `/` separators on every platform, as git writes them. */
export function toPosix(path, separator = sep) {
  return separator === '/' ? path : path.split(separator).join('/');
}

/**
 * A directory with a `.git` of its own is another checkout: a Claude Code worktree
 * (`.claude/worktrees/<name>`, a `.git` file) or a nested repository. Its images belong
 * to another session or project, and reading them buried the repository's own findings
 * under copies (measured 2026-12-01: 1,133 worktree entries before 26 of the repository).
 */
function isOtherCheckout(dir) {
  return existsSync(join(dir, '.git'));
}

function walk(dir, root, depth, out) {
  if (depth > 6) return;
  let entries;
  try {
    entries = readdirSync(dir, { withFileTypes: true });
  } catch {
    return;
  }
  for (const e of entries) {
    const full = join(dir, e.name);
    if (e.isDirectory()) {
      if (SKIP_DIRS.has(e.name) || isOtherCheckout(full)) continue;
      walk(full, root, depth + 1, out);
    } else if (e.isFile()) {
      const rel = toPosix(relative(root, full));
      if (kindOf(rel)) out.push(rel);
    }
  }
}

/** Files with image references in the working tree, relative to `root`. */
export function listWorkingTreeFiles(root) {
  const out = [];
  walk(root, root, 0, out);
  return out.sort();
}

function git(root, args) {
  return execFileSync('git', ['-C', root, ...args], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, stdio: ['ignore', 'pipe', 'ignore'] });
}

/** Long-lived branches that exist on origin, in a fixed order. */
export function longLivedRefs(root) {
  const refs = [];
  for (const b of LONG_LIVED_BRANCHES) {
    try {
      git(root, ['rev-parse', '--verify', '--quiet', `refs/remotes/origin/${b}`]);
      refs.push(`origin/${b}`);
    } catch {
      /* branch absent */
    }
  }
  return refs;
}

function sourceFromRef(root, ref) {
  const files = git(root, ['ls-tree', '-r', '--name-only', ref])
    .split('\n')
    .filter((p) => p && kindOf(p) && !p.split('/').some((seg) => SKIP_DIRS.has(seg)));
  return files.map((path) => ({ path, text: git(root, ['show', `${ref}:${path}`]) }));
}

function sourceFromTree(root) {
  return listWorkingTreeFiles(root).map((path) => ({ path, text: readFileSync(join(root, path), 'utf8') }));
}

/** Image references found in a set of files: `[{ path, line, role, image, ref }]`. */
export function collectReferences(files) {
  const out = [];
  for (const { path, text } of files) {
    const kind = kindOf(path);
    for (const e of extract(kind, text)) out.push({ ...e, path, ref: parseImageRef(e.image) });
  }
  return out;
}

// ── Registry ─────────────────────────────────────────────────────────────────

const MANIFEST_ACCEPT = [
  'application/vnd.oci.image.index.v1+json',
  'application/vnd.docker.distribution.manifest.list.v2+json',
  'application/vnd.oci.image.manifest.v1+json',
  'application/vnd.docker.distribution.manifest.v2+json',
].join(', ');

export function registryHost(registry) {
  return registry === 'docker.io' ? 'registry-1.docker.io' : registry;
}

/** `Bearer realm="…",service="…",scope="…"` -> { realm, service, scope }. */
export function parseChallenge(header) {
  if (!header || !/^bearer\s/i.test(header)) return null;
  const out = {};
  for (const m of header.matchAll(/(\w+)="([^"]*)"/g)) out[m[1].toLowerCase()] = m[2];
  return out.realm ? out : null;
}

/**
 * Reads an image config anonymously, the way `docker pull` does: a 401 names the
 * token service, an anonymous token opens public repositories. A multi-platform
 * index is narrowed to linux/amd64. Returns the manifest digest of the reference
 * (the index digest for a multi-platform image), the config's Env and labels.
 */
export async function fetchImageConfig(ref, fetchFn = fetch) {
  const base = `https://${registryHost(ref.registry)}/v2/${ref.repository}`;
  let auth = null;
  const get = async (url, accept) => {
    const headers = { Accept: accept };
    if (auth) headers.Authorization = auth;
    let res = await fetchFn(url, { headers, signal: AbortSignal.timeout(FETCH_TIMEOUT_MS) });
    if (res.status === 401 && !auth) {
      const ch = parseChallenge(res.headers.get('www-authenticate'));
      if (!ch) throw new Error(`registry ${ref.registry} refused anonymous access`);
      const q = new URLSearchParams();
      if (ch.service) q.set('service', ch.service);
      q.set('scope', ch.scope ?? `repository:${ref.repository}:pull`);
      const tr = await fetchFn(`${ch.realm}?${q}`, { signal: AbortSignal.timeout(FETCH_TIMEOUT_MS) });
      if (!tr.ok) throw new Error(`token request at ${ref.registry} answered ${tr.status}`);
      const tj = await tr.json();
      const token = tj.token ?? tj.access_token;
      if (!token) throw new Error(`no token from ${ref.registry}`);
      auth = `Bearer ${token}`;
      headers.Authorization = auth;
      res = await fetchFn(url, { headers, signal: AbortSignal.timeout(FETCH_TIMEOUT_MS) });
    }
    if (!res.ok) throw new Error(`${url.replace(/^https:\/\//, '')} answered ${res.status}`);
    return res;
  };
  const reference = ref.digest ?? ref.tag ?? 'latest';
  let res = await get(`${base}/manifests/${reference}`, MANIFEST_ACCEPT);
  const digest = res.headers.get('docker-content-digest') ?? (ref.digest || null);
  let manifest = await res.json();
  if (Array.isArray(manifest.manifests)) {
    const pick =
      manifest.manifests.find((m) => m.platform?.os === 'linux' && m.platform?.architecture === 'amd64') ??
      manifest.manifests.find((m) => m.platform?.os === 'linux');
    if (!pick) throw new Error('no linux image in the index');
    res = await get(`${base}/manifests/${pick.digest}`, MANIFEST_ACCEPT);
    manifest = await res.json();
  }
  if (!manifest.config?.digest) throw new Error('manifest without config');
  const cfg = await (await get(`${base}/blobs/${manifest.config.digest}`, '*/*')).json();
  const env = {};
  for (const e of cfg.config?.Env ?? []) {
    const i = e.indexOf('=');
    if (i > 0) env[e.slice(0, i)] = e.slice(i + 1);
  }
  return { digest, env, labels: cfg.config?.Labels ?? {} };
}

/** The reference text crane takes: `node@sha256:…`, `ghcr.io/org/app:1.2.3`. */
export function craneReference(ref) {
  const name = ref.registry === 'docker.io' ? ref.repository.replace(/^library\//, '') : `${ref.registry}/${ref.repository}`;
  return ref.digest ? `${name}@${ref.digest}` : `${name}:${ref.tag ?? 'latest'}`;
}

/**
 * Fallback when the anonymous registry request fails (Docker Hub allows 100 anonymous
 * pulls per hour and IP, measured 2026-12-01, and a private registry wants a login):
 * crane reads with the developer's own registry credentials.
 */
export function fetchImageConfigWithCrane(ref, run = execFileSync) {
  const target = craneReference(ref);
  const opts = { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: FETCH_TIMEOUT_MS };
  const digest = ref.digest ?? run('crane', ['digest', target], opts).trim();
  const cfg = JSON.parse(run('crane', ['config', target, '--platform', 'linux/amd64'], opts));
  const env = {};
  for (const e of cfg.config?.Env ?? []) {
    const i = e.indexOf('=');
    if (i > 0) env[e.slice(0, i)] = e.slice(i + 1);
  }
  return { digest, env, labels: cfg.config?.Labels ?? {} };
}

const CACHE_ENV_KEYS = ['NODE_VERSION', 'BUN_VERSION', 'DENO_VERSION'];
const CACHE_LABEL_KEYS = ['org.opencontainers.image.source', 'org.opencontainers.image.title', 'org.opencontainers.image.version'];
const TAG_TTL_MS = 6 * 60 * 60 * 1000;

export function defaultCachePath() {
  if (process.env.LT_RUNTIME_IMAGES_CACHE) return process.env.LT_RUNTIME_IMAGES_CACHE;
  return join(process.env.XDG_CACHE_HOME || join(homedir(), '.cache'), 'lt-dev', 'runtime-images.json');
}

/**
 * Wraps a resolver with a file cache. A digest never changes what it points to, so its
 * answer is kept for good; a tag moves, so its answer is kept for six hours. Only the
 * runtime fields are stored.
 */
export function cachedResolver(resolver, cachePath, now = () => Date.now()) {
  let store = {};
  try {
    store = JSON.parse(readFileSync(cachePath, 'utf8'));
  } catch {
    store = {};
  }
  let dirty = false;
  const keyOf = (ref) => `${ref.registry}/${ref.repository}${ref.digest ? `@${ref.digest}` : `:${ref.tag ?? 'latest'}`}`;
  const pick = (obj, keys) => Object.fromEntries(keys.filter((k) => obj?.[k] !== undefined).map((k) => [k, obj[k]]));
  const resolveCached = async (ref) => {
    const key = keyOf(ref);
    const hit = store[key];
    if (hit && (ref.digest || now() - hit.at < TAG_TTL_MS)) return { digest: hit.digest, env: hit.env, labels: hit.labels };
    const got = await resolver(ref);
    store[key] = { at: now(), digest: got.digest, env: pick(got.env, CACHE_ENV_KEYS), labels: pick(got.labels, CACHE_LABEL_KEYS) };
    dirty = true;
    return got;
  };
  resolveCached.save = () => {
    if (!dirty) return;
    try {
      mkdirSync(dirname(cachePath), { recursive: true });
      writeFileSync(cachePath, JSON.stringify(store));
    } catch {
      /* a cache that cannot be written only costs requests */
    }
  };
  return resolveCached;
}

/** The runtime an image config declares: Node, Bun or Deno, with its version text. */
export function runtimeFromConfig({ env = {}, labels = {} }) {
  if (env.NODE_VERSION) return { name: 'node', version: env.NODE_VERSION };
  if (env.BUN_VERSION) return { name: 'bun', version: env.BUN_VERSION };
  const src = `${labels['org.opencontainers.image.source'] ?? ''} ${labels['org.opencontainers.image.title'] ?? ''}`;
  if (/oven-sh\/bun|^\s*bun\s*$/i.test(src) && labels['org.opencontainers.image.version'])
    return { name: 'bun', version: labels['org.opencontainers.image.version'] };
  if (env.DENO_VERSION) return { name: 'deno', version: env.DENO_VERSION };
  return null;
}

// ── Release data ─────────────────────────────────────────────────────────────

async function fetchJson(url, fetchFn) {
  const res = await fetchFn(url, { signal: AbortSignal.timeout(FETCH_TIMEOUT_MS) });
  if (!res.ok) throw new Error(`${url} answered ${res.status}`);
  return res.json();
}

export async function loadNodeData({ data, fetchFn = fetch } = {}) {
  if (data) {
    return {
      index: JSON.parse(readFileSync(join(data, 'index.json'), 'utf8')),
      schedule: JSON.parse(readFileSync(join(data, 'schedule.json'), 'utf8')),
    };
  }
  const [index, schedule] = await Promise.all([fetchJson(NODE_INDEX_URL, fetchFn), fetchJson(NODE_SCHEDULE_URL, fetchFn)]);
  return { index, schedule };
}

/**
 * One Node line from the release index and the schedule: newest release, newest
 * security release, every security release, end of life.
 */
export function nodeLine(major, { index, schedule }, today) {
  const releases = index
    .filter((r) => !String(r.version).includes('-') && parseVersion(r.version)?.[0] === major)
    .sort((a, b) => compareVersions(b.version, a.version));
  const sched = schedule[`v${major}`] ?? null;
  const security = releases.filter((r) => r.security).map((r) => ({ date: r.date, version: r.version.replace(/^v/, '') }));
  return {
    end: sched?.end ?? null,
    // A line the schedule does not list (0.x and the like) is long past its end.
    eol: sched?.end ? sched.end < today : true,
    known: releases.length > 0,
    lts: Boolean(sched?.lts && sched.lts <= today),
    major,
    newest: releases[0]?.version.replace(/^v/, '') ?? null,
    newestSecurity: security[0]?.version ?? null,
    security,
  };
}

/** Supported lines (not end of life, with a security release), ascending. */
export function supportedNodeLines(data, today) {
  const majors = [...new Set(data.index.map((r) => parseVersion(r.version)?.[0]).filter((m) => m !== undefined))];
  return majors
    .map((m) => nodeLine(m, data, today))
    .filter((l) => l.known && !l.eol && l.newestSecurity && (l.lts || l.major % 2 === 0))
    .sort((a, b) => a.major - b.major);
}

/** The line to move to from an end-of-life one: the newest line in LTS. */
export function recommendedNodeLine(data, today) {
  const lts = supportedNodeLines(data, today).filter((l) => l.lts);
  return lts[lts.length - 1] ?? null;
}

export function evaluateNode(versionText, data, today, advisories = KNOWN_EXPLOITED) {
  const v = parseVersion(versionText);
  if (!v) return { level: 'info', reasons: [`unreadable Node version "${versionText}"`], status: 'unknown' };
  const line = nodeLine(v[0], data, today);
  if (!line.known) return { level: 'info', reasons: [`Node ${fmt(v)}: line ${v[0]} is not in the release index`], status: 'unknown' };
  const reasons = [];
  const kev = advisories.filter((a) => {
    if (!a.node) return false;
    const fixed = a.node[v[0]];
    if (fixed) return compareVersions(v, fixed) < 0;
    return line.eol && v[0] < Math.max(...Object.keys(a.node).map(Number));
  });
  for (const a of kev) {
    const fixed = a.node[v[0]];
    reasons.push(
      `${a.cve} (${a.title}), on the CISA KEV list since ${a.kevAdded}: ${fixed ? `fixed in ${fixed}` : `line ${v[0]} never received the fix`}. ${a.source}`,
    );
  }
  const missed = line.security.filter((s) => compareVersions(v, s.version) < 0);
  if (line.eol) reasons.push(`Node ${v[0]} is end of life since ${line.end ?? 'its successor'}: no security fixes at all`);
  if (missed.length)
    reasons.push(`misses ${missed.length} security release(s) of line ${v[0]}: ${missed.map((s) => `${s.version} (${s.date})`).join(', ')}`);
  const level = kev.length || line.eol ? 'urgent' : missed.length ? 'action' : 'ok';
  const target = line.eol ? recommendedNodeLine(data, today)?.newestSecurity ?? null : missed.length ? line.newestSecurity : null;
  return { exposure: kev.map((a) => a.exposure), kev: kev.map((a) => a.cve), level, reasons, status: level === 'ok' ? 'current' : 'vulnerable', target };
}

export function evaluateBun(versionText, advisories = KNOWN_EXPLOITED, securityReleases = BUN_SECURITY_RELEASES) {
  const v = parseVersion(versionText);
  if (!v) return { level: 'info', reasons: [`unreadable Bun version "${versionText}"`], status: 'unknown' };
  const kev = advisories.filter((a) => a.bun && compareVersions(v, a.bun) < 0);
  const reasons = kev.map((a) => `${a.cve} (${a.title}), on the CISA KEV list since ${a.kevAdded}: fixed in Bun ${a.bun}. ${a.source}`);
  const missed = securityReleases.filter((s) => compareVersions(v, s.version) < 0);
  if (missed.length) reasons.push(`misses Bun security release(s): ${missed.map((s) => `${s.version} (${s.date}: ${s.note})`).join(', ')}`);
  const level = kev.length ? 'urgent' : missed.length ? 'action' : 'ok';
  const target = missed.length ? missed[missed.length - 1].version : null;
  return { exposure: kev.map((a) => a.exposure), kev: kev.map((a) => a.cve), level, reasons, status: level === 'ok' ? 'current' : 'vulnerable', target };
}

// ── engines.node ─────────────────────────────────────────────────────────────

const INF = [Infinity, 0, 0];
const maxV = (a, b) => (compareVersions(a, b) >= 0 ? a : b);
const minV = (a, b) => (a[0] === Infinity ? b : b[0] === Infinity ? a : compareVersions(a, b) <= 0 ? a : b);

function partial(text) {
  const m = /^v?(\d+|[xX*])(?:\.(\d+|[xX*]))?(?:\.(\d+|[xX*]))?$/.exec(text);
  if (!m) return null;
  const n = (s) => (s === undefined || /[xX*]/.test(s) ? null : Number(s));
  return [n(m[1]), n(m[2]), n(m[3])];
}

/** One `||` alternative of a semver range as [lowest admitted, exclusive upper bound], or null. */
export function rangeBounds(alternative) {
  let lo = [0, 0, 0];
  let hi = INF;
  const tokens = alternative
    .trim()
    .replace(/(>=|<=|>|<|=|\^|~)\s+/g, '$1')
    .split(/\s+/)
    .filter(Boolean);
  if (tokens.length === 0) return { hi, lo };
  for (const tok of tokens) {
    const m = /^(>=|<=|>|<|=|\^|~)?(.+)$/.exec(tok);
    const op = m[1] ?? '';
    const p = partial(m[2]);
    if (!p || p[0] === null) {
      if (op === '' && /^[xX*]$/.test(m[2])) continue;
      return null;
    }
    const [M, mi, pa] = p;
    const low = [M, mi ?? 0, pa ?? 0];
    if (op === '>=') lo = maxV(lo, low);
    else if (op === '>') lo = maxV(lo, mi === null ? [M + 1, 0, 0] : pa === null ? [M, mi + 1, 0] : [M, mi, pa + 1]);
    else if (op === '<') hi = minV(hi, low);
    else if (op === '<=') hi = minV(hi, mi === null ? [M + 1, 0, 0] : pa === null ? [M, mi + 1, 0] : [M, mi, pa + 1]);
    else if (op === '^') {
      lo = maxV(lo, low);
      hi = minV(hi, M > 0 ? [M + 1, 0, 0] : [0, (mi ?? 0) + 1, 0]);
    } else if (op === '~') {
      lo = maxV(lo, low);
      hi = minV(hi, mi === null ? [M + 1, 0, 0] : [M, mi + 1, 0]);
    } else {
      lo = maxV(lo, low);
      hi = minV(hi, mi === null ? [M + 1, 0, 0] : pa === null ? [M, mi + 1, 0] : [M, mi, pa + 1]);
    }
  }
  return { hi, lo };
}

/**
 * Where an `engines.node` range admits a Node below the security minimum of a
 * supported line, or an end-of-life line, and the range that admits neither.
 */
export function evaluateEngines(range, data, today) {
  const alternatives = String(range).split('||').map(rangeBounds);
  if (alternatives.some((a) => a === null)) return { level: 'info', range, status: 'unparsed' };
  const supported = supportedNodeLines(data, today);
  const violations = [];
  for (const line of supported) {
    const start = [line.major, 0, 0];
    const next = [line.major + 1, 0, 0];
    for (const { lo, hi } of alternatives) {
      const from = maxV(lo, start);
      if (compareVersions(from, next) >= 0 || (hi[0] !== Infinity && compareVersions(from, hi) >= 0)) continue;
      if (compareVersions(from, line.newestSecurity) < 0) {
        violations.push(`admits ${fmt(from)}, below the security minimum ${line.newestSecurity} of line ${line.major}`);
        break;
      }
    }
  }
  const eolAdmitted = [];
  const majors = [...new Set(data.index.map((r) => parseVersion(r.version)?.[0]).filter((m) => m !== undefined))].sort((a, b) => a - b);
  for (const m of majors) {
    const line = nodeLine(m, data, today);
    if (!line.eol) continue;
    const admitted = alternatives.some(({ lo, hi }) => {
      const from = maxV(lo, [m, 0, 0]);
      return compareVersions(from, [m + 1, 0, 0]) < 0 && (hi[0] === Infinity || compareVersions(from, hi) < 0);
    });
    if (admitted) eolAdmitted.push(m);
  }
  if (eolAdmitted.length) violations.push(`admits end-of-life line(s) ${eolAdmitted.join(', ')}`);
  const lowest = Math.min(...alternatives.map((a) => a.lo[0]));
  const keep = supported.filter((l) => l.major >= lowest);
  const lines = keep.length ? keep : supported;
  const suggested = lines.map((l, i) => (i === lines.length - 1 ? `>=${l.newestSecurity}` : `^${l.newestSecurity}`)).join(' || ');
  return { level: violations.length ? 'info' : 'ok', range, status: violations.length ? 'below-minimum' : 'current', suggested, violations };
}

function packageJsonFiles(root) {
  const out = [];
  const visit = (dir, depth) => {
    if (depth > 3) return;
    let entries;
    try {
      entries = readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const e of entries) {
      if (e.isDirectory() && !SKIP_DIRS.has(e.name) && !e.name.startsWith('.') && !isOtherCheckout(join(dir, e.name)))
        visit(join(dir, e.name), depth + 1);
      else if (e.isFile() && e.name === 'package.json') out.push(toPosix(relative(root, join(dir, e.name))));
    }
  };
  visit(root, 0);
  return out.sort();
}

// ── Check ────────────────────────────────────────────────────────────────────

const DEPLOYED = new Set(['runtime', 'service']);

/** Evaluates one reference whose runtime is known. */
export function evaluateEntry(entry, runtime, data, today) {
  const deployed = DEPLOYED.has(entry.role);
  const findings = [];
  let verdict = { level: 'ok', reasons: [] };
  if (runtime?.name === 'node') verdict = evaluateNode(runtime.version, data, today);
  else if (runtime?.name === 'bun') verdict = evaluateBun(runtime.version);
  else if (runtime?.name === 'deno') verdict = { level: 'info', reasons: ['Deno: no security feed is checked; read its advisories by hand'], status: 'unrated' };
  let level = verdict.level;
  if (!deployed && (level === 'urgent' || level === 'action')) {
    level = 'info';
    findings.push(`${entry.role} image, not deployed: fix it together with the deployed one`);
  }
  if (runtime && !entry.ref.digest && !versionInTag(entry.ref.tag)) {
    findings.push(`floating tag "${entry.ref.tag ?? 'latest'}": the version depends on the build date and the builder's cache`);
    if (deployed && LEVEL_RANK[level] < LEVEL_RANK.action) level = 'action';
  }
  if (runtime && entry.ref.digest && !versionInTag(entry.ref.tag)) {
    findings.push('pinned by digest without a version in the tag: write `<image>:<x.y.z>-<variant>@sha256:…`');
    if (LEVEL_RANK[level] < LEVEL_RANK.info) level = 'info';
  }
  return { ...verdict, level, notes: findings };
}

/** Image reference text for the fix: `node:24.22.3-alpine@sha256:…`. */
export function fixReference(entry, runtime, target, digest) {
  if (!target) return null;
  const name = runtimeByName(entry.ref);
  if (!name || name !== runtime?.name) return null;
  const variant = tagVariant(entry.ref.tag);
  const tag = variant ? `${target}-${variant}` : target;
  return `${displayName(entry.ref)}:${tag}${digest ? `@${digest}` : ''}`;
}

export function maxLevel(levels) {
  return levels.reduce((a, b) => (LEVEL_RANK[b] > LEVEL_RANK[a] ? b : a), 'ok');
}

/**
 * 2 urgent, 1 action; otherwise 3 when a deployed image or a branch could not be checked
 * (`blind`), so a caller reading only the exit code never takes an unread runtime for a
 * current one; 0 when everything was read and nothing is above info.
 */
export function exitCodeOf(level, blind = 0) {
  if (level === 'urgent') return EXIT.URGENT;
  if (level === 'action') return EXIT.WARN;
  return blind > 0 ? EXIT.ERROR : EXIT.OK;
}

/**
 * Runs the whole check. `resolve(ref)` returns `{ digest, env, labels }` for an image
 * reference (the registry in production, a stub in tests).
 */
export async function runCheck({ root, refs = [], data, today, resolveImage, allImages = false }) {
  const sources = [{ files: sourceFromTree(root), name: 'working tree' }];
  for (const r of refs) {
    try {
      sources.push({ files: sourceFromRef(root, r), name: r });
    } catch (e) {
      sources.push({ error: `cannot read ${r}: ${e.message}`, files: [], name: r });
    }
  }
  const cache = new Map();
  const resolveOnce = (ref) => {
    const key = ref.raw;
    if (!cache.has(key)) cache.set(key, resolveImage(ref).then((v) => ({ v }), (e) => ({ e })));
    return cache.get(key);
  };
  const errors = [];
  const results = [];
  for (const source of sources) {
    if (source.error) errors.push(source.error);
    const entries = [];
    for (const entry of collectReferences(source.files)) {
      const { ref } = entry;
      if (ref.scratch) continue;
      if (ref.unresolvable) {
        entries.push({ ...entry, level: 'info', notes: [`built from a variable (${ref.raw}); resolve it by hand`], status: 'unresolved' });
        continue;
      }
      const byName = runtimeByName(ref);
      if (!allImages && !byName && NON_RUNTIME_IMAGES.has(ref.repository)) continue;
      const got = await resolveOnce(ref);
      let runtime = null;
      let digest = null;
      if (got.e) {
        const tagVersion = byName ? versionInTag(ref.tag) : null;
        // A full-version tag of an official runtime image is that version. Next to a digest
        // the tag is only a label: Docker runs the digest, so the tag may raise the level,
        // never clear it.
        if (tagVersion && !ref.digest) runtime = { name: byName, source: 'tag', version: fmt(tagVersion) };
        else {
          let fromTag = null;
          if (tagVersion) {
            const v = evaluateEntry(entry, { name: byName, version: fmt(tagVersion) }, data, today);
            if (LEVEL_RANK[v.level] > LEVEL_RANK.info) fromTag = v;
          }
          const notes = [`not resolved: ${got.e.message}`];
          if (ref.digest) notes.push('the digest decides what runs and its version was not read; the tag is only a label');
          entries.push({
            ...entry,
            kev: fromTag?.kev ?? [],
            level: fromTag?.level ?? 'info',
            notes,
            reasons: fromTag ? fromTag.reasons.map((r) => `per its tag: ${r}`) : [],
            runtime: byName ? { name: byName } : null,
            status: 'unresolved',
          });
          continue;
        }
      } else {
        runtime = runtimeFromConfig(got.v);
        digest = got.v.digest;
      }
      if (!runtime) continue;
      const verdict = evaluateEntry(entry, runtime, data, today);
      let fix = null;
      if (verdict.target) {
        const variant = tagVariant(ref.tag);
        const targetRef = parseImageRef(`${displayName(ref)}:${variant ? `${verdict.target}-${variant}` : verdict.target}`);
        let targetDigest = null;
        if (runtimeByName(ref)) {
          const t = await resolveOnce(targetRef);
          if (!t.e) targetDigest = t.v.digest;
        }
        fix = fixReference(entry, runtime, verdict.target, targetDigest) ?? `a ${displayName(ref)} release built on ${runtime.name} ${verdict.target} or newer`;
      } else if (runtimeByName(ref) === runtime.name && parseVersion(runtime.version) && !versionInTag(ref.tag)) {
        // Current, but floating or pinned without a readable version: pin what it is today.
        const exact = fmt(parseVersion(runtime.version));
        let pinDigest = ref.digest;
        if (!pinDigest) {
          const variant = tagVariant(ref.tag);
          const t = await resolveOnce(parseImageRef(`${displayName(ref)}:${variant ? `${exact}-${variant}` : exact}`));
          pinDigest = t.e ? null : t.v.digest;
        }
        fix = fixReference(entry, runtime, exact, pinDigest);
      }
      entries.push({ ...entry, digest, fix, runtime, ...verdict });
    }
    results.push({ entries, source: source.name });
  }
  const engines = [];
  for (const path of packageJsonFiles(root)) {
    let pkg;
    try {
      pkg = JSON.parse(readFileSync(join(root, path), 'utf8'));
    } catch {
      continue;
    }
    const range = pkg?.engines?.node;
    if (!range) continue;
    engines.push({ path, ...evaluateEngines(range, data, today) });
  }
  const level = maxLevel([...results.flatMap((r) => r.entries.map((e) => e.level)), ...engines.map((e) => e.level)]);
  const unchecked = results.flatMap((r) => r.entries.filter((e) => e.status === 'unresolved' || e.status === 'unrated'));
  // Images built from a variable are the project's own, built from the Dockerfiles read above.
  const blind = unchecked.filter((e) => DEPLOYED.has(e.role) && !e.ref.unresolvable).length + errors.length;
  return { blind, engines, errors, level, notChecked: unchecked.length, results, today };
}

// ── Report ───────────────────────────────────────────────────────────────────

export function formatReport(report) {
  const lines = [`# runtime images (as of ${report.today})`, ''];
  for (const { entries, source } of report.results) {
    lines.push(`## ${source}`);
    if (entries.length === 0) lines.push('no image with a JavaScript runtime');
    for (const e of entries.sort((a, b) => LEVEL_RANK[b.level] - LEVEL_RANK[a.level])) {
      const rt = e.runtime?.version ? `${e.runtime.name} ${e.runtime.version}${e.runtime.source === 'tag' ? ' (from the tag, not resolved)' : ''}` : (e.runtime?.name ?? 'unknown');
      lines.push(`${e.level.toUpperCase().padEnd(6)} ${e.path}:${e.line} [${e.role}] ${e.ref.raw} -> ${rt}`);
      for (const r of e.reasons ?? []) lines.push(`       ${r}`);
      for (const n of e.notes ?? []) lines.push(`       note: ${n}`);
      if (e.fix) lines.push(`       fix: ${e.fix}`);
    }
    lines.push('');
  }
  const exploited = KNOWN_EXPLOITED.filter((a) => report.results.some((r) => r.entries.some((e) => e.kev?.includes(a.cve))));
  if (exploited.length) {
    lines.push('## known-exploited advisories met above');
    for (const a of exploited) lines.push(`${a.cve}: ${a.title}. Exposure: ${a.exposure}`);
    lines.push('');
  }
  if (report.engines.length) {
    lines.push('## engines.node');
    for (const e of report.engines) {
      if (e.status === 'unparsed') lines.push(`INFO   ${e.path}: "${e.range}" not parsed`);
      else if (e.violations.length) lines.push(`INFO   ${e.path}: "${e.range}" ${e.violations.join('; ')}; suggested "${e.suggested}"`);
      else lines.push(`OK     ${e.path}: "${e.range}"`);
    }
    lines.push('');
  }
  for (const err of report.errors) lines.push(`error: ${err}`);
  if (report.notChecked || report.errors.length)
    lines.push(
      `not checked: ${report.notChecked} image reference(s) whose runtime could not be read or has no security feed` +
        (report.blind ? `; ${report.blind} of them deployed or unreadable branches (exit 3 unless something is urgent or action)` : ''),
    );
  lines.push(`level: ${report.level}`);
  return lines.join('\n');
}

// ── CLI ──────────────────────────────────────────────────────────────────────

async function main(argv) {
  let args;
  try {
    args = parseArgs(argv);
  } catch (e) {
    console.error(e.message);
    console.error(HELP);
    return EXIT.ERROR;
  }
  if (args.help) {
    console.log(HELP);
    return EXIT.OK;
  }
  const root = resolve(args.dir);
  if (!existsSync(root) || !statSync(root).isDirectory()) {
    console.error(`not a directory: ${root}`);
    return EXIT.ERROR;
  }
  const today = args.today ?? new Date().toISOString().slice(0, 10);
  let data;
  try {
    data = await loadNodeData({ data: args.data });
  } catch (e) {
    console.error(`Node release data unavailable, runtime check not done: ${e.message}`);
    return EXIT.ERROR;
  }
  const refs = [...args.refs];
  if (args.branches) for (const r of longLivedRefs(root)) if (!refs.includes(r)) refs.push(r);
  const fromRegistry = async (ref) => {
    try {
      return await fetchImageConfig(ref);
    } catch (e) {
      try {
        return fetchImageConfigWithCrane(ref);
      } catch {
        throw e;
      }
    }
  };
  let resolveImage = args.registry ? fromRegistry : () => Promise.reject(new Error('registry lookups disabled'));
  if (args.registry && args.cache) resolveImage = cachedResolver(fromRegistry, defaultCachePath());
  const report = await runCheck({ allImages: args.allImages, data, refs, resolveImage, root, today });
  resolveImage.save?.();
  console.log(args.json ? JSON.stringify(report, null, 2) : formatReport(report));
  return exitCodeOf(report.level, report.blind);
}

const invokedDirectly = process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url);
if (invokedDirectly) main(process.argv.slice(2)).then((code) => process.exit(code));
