#!/usr/bin/env node
// check-diff-risks.mjs
//
// Looks for patterns that often mean a security hole, in the lines a change ADDS. It gives the reviewers places to look
// at; it decides nothing. A hit is a suspicion: whether somebody can use it is the reviewer's to prove, and no hit says
// nothing about ownership checks, sessions or who may fetch a file, which no pattern can see.
//
// Range: from the merge base with --base to the working tree, untracked files included, as /lt-dev:review reads it.
// Levels: suspicion (settle it) · hint (often fine, look once). `local` marks files only a developer's machine uses.
// The output names rule, file and line, never the line itself: it may hold a secret, and it is foreign text.
//
// Exit codes: 0 no hit · 1 hits · 3 not answerable (no git repository, unknown ref, usage).
//
// Dependency-free (Node >= 20). Pure functions are exported for check-diff-risks.test.mjs.

import { execFileSync } from 'node:child_process';
import { lstatSync, readFileSync, realpathSync } from 'node:fs';
import { basename, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const MAX_PER_RULE = 8;
const MAX_FILE_BYTES = 1024 * 1024;
const MAX_LINE = 5000;

const HELP = `check-diff-risks.mjs: which added lines deserve a security look?

Usage: node check-diff-risks.mjs --base <ref> [--dir <repo>] [--json]`;

const COMPOSE = /(^|\/)(docker-)?(compose|stack)[^/]*\.ya?ml$/i;
const DOCKERFILE = /(^|\/)([^/]*\.)?(Dockerfile|Containerfile)(\.[^/]*)?$/i;
const GITHUB_CI = /(^|\/)\.github\/(workflows|actions)\/.*\.ya?ml$/;
const GITLAB_CI = /(^|\/)[^/]*\.?gitlab-ci[^/]*\.ya?ml$/;
const CODE = /\.(ts|tsx|mts|cts|js|mjs|cjs|vue)$/;
const SHELLISH = /\.(sh|bash|zsh|ya?ml)$|(^|\/)(package\.json|\.npmrc|\.gitconfig)$|Dockerfile/;
const GENERATED = /(^|\/)(node_modules|dist|\.output|\.nuxt)\/|(^|\/)(pnpm-lock\.yaml|package-lock\.json|yarn\.lock|bun\.lock)$|\.min\.js$|\.(gen|generated)\.ts$/;
const TEST = /(^|\/)(tests?|__tests__|e2e|spec|fixtures?|evals)\/|\.(spec|test|e2e-spec)\.[a-z]+$/;
const LOCAL = /(^|\/)[^/]*(local|dev|override|test|e2e)[^/]*\.ya?ml$|(^|\/)\.devcontainer\//i;
const SECRET = '(?:[A-Z0-9_]*(?:SECRET|PASSWORD|PASSWD|TOKEN|PRIVATE_KEY|API_?KEY|ACCESS_KEY|CREDENTIALS)[A-Z0-9_]*)';
const CI = (path) => GITHUB_CI.test(path) || GITLAB_CI.test(path);

/** One added line decides. `re` may be a function (line, path) */
const LINE_RULES = [
  { id: 'compose-docker-socket', files: COMPOSE, re: /docker\.sock/, text: 'the Docker socket in a container is root on the host' },
  { id: 'compose-external-network', files: COMPOSE, level: 'hint', re: /^\s*external:\s*true/, text: 'a network shared with other stacks: only the service behind the proxy belongs in it' },
  { id: 'compose-env-file', files: COMPOSE, level: 'hint', re: /^\s*(-\s*)?env_file\s*:?/, text: 'the container gets every value of the file: does it need all of them?' },
  { id: 'compose-privileged', files: COMPOSE, re: /^\s*(privileged:\s*true|(network_mode|pid):\s*["']?host)/, text: 'the container is not separated from the host' },
  { id: 'docker-secret-in-layer', files: DOCKERFILE, re: new RegExp(`^\\s*(ARG|ENV)\\s+(?:.*\\s)?${SECRET}\\b`), text: 'ARG and ENV stay readable in the image: use a build secret mount or a runtime variable' },
  { id: 'docker-secret-file', files: DOCKERFILE, re: /^\s*(COPY|ADD)\s.*(\.env(\.(?!example)[\w-]+)?|\.npmrc|\.netrc|id_(rsa|ed25519)|\.pem|\.key)(\s|$)/, text: 'a file with credentials stays in an image layer, also when a later step deletes it' },
  { id: 'ci-pull-request-target', files: GITHUB_CI, re: /\b(pull_request_target|workflow_run)\b/, text: 'runs with the rights of the repository: it must never check out or execute the proposed state' },
  { id: 'ci-untrusted-input', files: GITHUB_CI, re: /\$\{\{[^}]*(github\.event\.(issue|pull_request|comment|review|head_commit|discussion|inputs)|github\.head_ref|inputs\.)/, level: 'hint', text: 'text from outside: hand it to a script through env, never inside the command' },
  { id: 'ci-write-all', files: GITHUB_CI, re: /permissions:\s*write-all/, text: 'the job token may write everything' },
  { id: 'ci-action-unpinned', files: GITHUB_CI, level: 'hint', re: /^\s*(-\s*)?uses:\s*(?!\.\/|docker:\/\/)[^@\s]+@(?![0-9a-f]{40}\b)/, text: 'a tag of an action can be moved: pin the commit SHA' },
  { id: 'ci-include-unpinned', files: GITLAB_CI, level: 'hint', re: /^\s*(-\s*)?remote:\s*["']?https?:/, text: 'an include from an address: its owner can change the pipeline' },
  { id: 'remote-script', files: SHELLISH, re: /\b(curl|wget)\b[^|;&]*\|\s*(sudo\s+)?(ba|z)?sh\b/, text: 'runs whatever the address answers' },
  { id: 'tls-off', files: /./, re: /rejectUnauthorized\s*:\s*false|NODE_TLS_REJECT_UNAUTHORIZED\s*[=:]\s*["']?0|strict-ssl\s*=\s*false|sslVerify\s*[= ]\s*false|tlsAllowInvalidCertificates\s*[=:]\s*true|StrictHostKeyChecking[= ]no|\bcurl\b[^|;]*\s(-[a-jl-zA-Z]*k[a-zA-Z]*|--insecure)(\s|$)/, text: 'the certificate or host key is not checked' },
  { id: 'trust-proxy-all', files: CODE, re: /trust proxy['"]\s*,\s*true|\btrustProxy\s*:\s*true/, text: 'every client writes its own address into X-Forwarded-For and so passes each limit per address: name the number of proxies' },
  { id: 'mongo-server-js', files: CODE, re: /["']?\$(where|function|accumulator)["']?\s*:/, text: 'JavaScript inside the database: input must never reach it' },
  { id: 'regexp-from-variable', files: /\.(ts|tsx|mts|cts|vue)$/, level: 'hint', re: /new RegExp\(\s*(?!["'/])[^)]*/, text: 'from user input it needs escaping: otherwise a pattern, or one that never ends' },
  { id: 'secret-fallback', files: CODE, re: new RegExp(`(process\\.env(\\.|\\[["'])|import\\.meta\\.env\\.)${SECRET}(["']\\])?\\s*(\\?\\?|\\|\\|)\\s*["'\`][^"'\`]+["'\`]`), text: 'a secret with a fallback in the code: a stage without the variable starts with a known value' },
  { id: 'install-without-lockfile', files: (path) => CI(path) || DOCKERFILE.test(path), re: /--no-frozen-lockfile|--no-lockfile|\bnpm (install|i)\b(?!.*(\s-g\b|--global))/, text: 'installs what the registry offers at that moment instead of the lockfile' },
  { id: 'release-age-off', files: /(^|\/)(pnpm-workspace\.yaml|\.npmrc|package\.json|bunfig\.toml)$/, re: /minimum-?release-?age["']?\s*[:=]\s*0\b/i, text: 'the waiting time for fresh packages is off' },
  { id: 'install-scripts-allowed', files: /(^|\/)(pnpm-workspace\.yaml|\.npmrc|package\.json)$/, re: /dangerouslyAllowAllBuilds["']?\s*[:=]\s*true|dangerously-allow-all-builds\s*=\s*true/, text: 'every package may run code while it is installed' },
  { id: 'install-script-added', files: /(^|\/)package\.json$/, level: 'hint', re: /^\s*"(pre|post)?install"\s*:/, text: 'runs on every machine that installs this' },
  { id: 'invisible-characters', files: /./, re: /[\u200B\u2060-\u2064\u202A-\u202E\u2066-\u2069]|[\u{E0000}-\u{E007F}]/u, text: 'invisible or direction-changing characters: the line does not say what it shows' },
  { id: 'hidden-behind-space', files: /./, re: /^(?!\s*\|).*\S[ \t]{100,}\S/, text: 'text far to the right of the line, outside the usual view' },
];

/** The file itself decides: it runs or steers tools as soon as somebody opens the checkout */
const AUTOSTART = /(^|\/)(\.claude\/(settings[^/]*\.json|hooks\/.*|commands\/.*|agents\/.*|skills\/.*)|\.mcp\.json|\.cursor\/.*|\.cursorrules|\.vscode\/(tasks|settings|launch)\.json|\.envrc|\.husky\/.*|\.githooks\/.*|\.devcontainer\/.*)$/;

const INTERNAL_PORTS = new Set([1433, 2375, 2376, 3306, 5432, 5601, 5672, 6379, 6380, 7700, 8086, 9000, 9001, 9090, 9200, 9300, 11211, 15672, 27017, 27018, 27019]);

/** Image -> what its service block must contain, or must not contain, to ask for a login */
const LOGINS = [
  { image: /(^|\/)mongo(db-community-server)?(:|@|$)/, needs: /MONGO(DB)?_INITDB_ROOT|--auth\b|--keyFile|authorization:\s*enabled/ },
  { image: /(^|\/)(redis|valkey|keydb|redis-stack[^:]*)(:|@|$)/, needs: /requirepass|--?aclfile|(REDIS|VALKEY)\w*_(PASSWORD|ARGS)/ },
  { image: /(^|\/)(postgres|postgis|pgvector|timescaledb[^:]*)(:|@|$)/, never: /POSTGRES_HOST_AUTH_METHOD["']?\s*[:=]\s*["']?trust/ },
  { image: /(^|\/)(mysql|mariadb)(:|@|$)/, never: /ALLOW_EMPTY(_ROOT)?_PASSWORD/ },
  { image: /(^|\/)(elasticsearch|opensearch)(:|@|$)/, never: /xpack\.security\.enabled["']?\s*[:=]\s*["']?false|DISABLE_SECURITY_PLUGIN["']?\s*[:=]\s*["']?true/ },
  { image: /(^|\/)meilisearch(:|@|$)/, needs: /MEILI_MASTER_KEY/ },
  { image: /(^|\/)minio(:|@|$)/, never: /minioadmin/ },
];

/** Services of a compose file: { name, start, lines } with 1-based line numbers. Indentation is enough for this. */
export function composeServices(content) {
  const lines = content.split('\n');
  const services = [];
  let inside = false;
  let depth = null;
  for (const [index, line] of lines.entries()) {
    if (/^\s*(#|$)/.test(line)) continue;
    const indent = line.search(/\S/);
    if (indent === 0) {
      inside = /^services\s*:/.test(line);
      depth = null;
      continue;
    }
    if (!inside) continue;
    depth ??= indent;
    if (indent === depth && /^\s*["']?[\w.-]+["']?\s*:/.test(line)) services.push({ lines: [], name: line.trim().replace(/["']?\s*:.*$/, '').replace(/^["']/, ''), start: index + 1 });
    services.at(-1)?.lines.push([index + 1, line]);
  }
  return services;
}

function portsOf(service) {
  const found = [];
  let inPorts = null;
  for (const [number, line] of service.lines) {
    const indent = line.search(/\S/);
    if (/^\s*ports\s*:/.test(line)) {
      inPorts = indent;
      for (const [entry] of line.matchAll(/["'][^"']+["']/g)) found.push([number, entry]);
      continue;
    }
    if (inPorts === null) continue;
    if (indent < inPorts || (indent === inPorts && !/^\s*-/.test(line))) inPorts = null;
    else found.push([number, line]);
  }
  return found;
}

function composeHits(path, content, added) {
  const hits = [];
  for (const service of composeServices(content)) {
    if (!service.lines.some(([number]) => added.has(number))) continue;
    for (const [number, entry] of portsOf(service)) {
      const short = /^\s*-?\s*["']?(?:(\[[^\]]+\]|[\d.]+):)?(?:[\d-]+|\$\{[^}]+\}):(\d+)(?:\/\w+)?["']?\s*(#.*)?$/.exec(entry);
      const target = Number(short?.[2] ?? /^\s*(?:-\s*)?target\s*:\s*["']?(\d+)/.exec(entry)?.[1]);
      const loopback = /^(127\.|\[::1\])/.test(short?.[1] ?? '');
      if (added.has(number) && INTERNAL_PORTS.has(target) && !loopback) {
        hits.push({ line: number, path, rule: 'compose-internal-port', text: `port ${target} is published: Docker opens it past the host firewall` });
      }
    }
    const block = service.lines.filter(([, line]) => !/^\s*#/.test(line));
    const image = block.map(([number, line]) => [number, /^\s*image\s*:\s*["']?([^\s"'#]+)/.exec(line)?.[1]]).find(([, name]) => name);
    const login = image && LOGINS.find((entry) => entry.image.test(image[1]));
    if (!login) continue;
    const text = block.map(([, line]) => line).join('\n');
    if (login.never?.test(text) || (login.needs && !login.needs.test(text))) {
      hits.push({ line: image[0], path, rule: 'compose-no-login', text: `service ${service.name.replace(/[^\w.-]/g, '')}: nothing in this file makes it ask for a login` });
    }
  }
  return hits;
}

/** An include of another GitLab project without a `ref:` follows its default branch */
function includeHits(path, content, added) {
  const lines = content.split('\n');
  return lines.flatMap((line, index) => {
    if (!/^\s*(-\s*)?project\s*:/.test(line)) return [];
    const near = lines.slice(Math.max(0, index - 3), index + 5);
    if (near.some((other) => /^\s*(-\s*)?ref\s*:/.test(other)) || !near.some((other) => /^\s*(-\s*)?file\s*:/.test(other))) return [];
    return added.has(index + 1) ? [{ level: 'hint', line: index + 1, path, rule: 'ci-include-unpinned', text: 'an include without `ref:` follows the other project\'s default branch' }] : [];
  });
}

export function scanFile(path, content, added) {
  if (GENERATED.test(path)) return [];
  const hits = [];
  if (AUTOSTART.test(path) && added.size > 0) {
    hits.push({ level: 'hint', line: Math.min(...added), path, rule: 'autostart', text: 'runs or steers a tool when the checkout is opened: read it as code' });
  }
  const lines = content.split('\n');
  for (const number of added) {
    const line = lines[number - 1] ?? '';
    if (line.length > MAX_LINE) continue;
    for (const rule of LINE_RULES) {
      const applies = typeof rule.files === 'function' ? rule.files(path) : rule.files.test(path);
      if (applies && rule.re.test(number === 1 ? line.replace(/^\uFEFF/, '') : line)) hits.push({ level: rule.level, line: number, path, rule: rule.id, text: rule.text });
    }
  }
  if (COMPOSE.test(path)) hits.push(...composeHits(path, content, added));
  if (GITLAB_CI.test(path)) hits.push(...includeHits(path, content, added));
  const local = TEST.test(path) || (COMPOSE.test(path) && LOCAL.test(path));
  return hits.map((hit) => ({ level: 'suspicion', ...Object.fromEntries(Object.entries(hit).filter(([, value]) => value !== undefined)), local }));
}

/** path -> added line numbers, from `git diff -U0` */
export function addedLines(diff) {
  const files = new Map();
  let current = null;
  let header = true;
  for (const line of diff.split('\n')) {
    if (line.startsWith('diff --git ')) {
      header = true;
      current = null;
    } else if (header && line.startsWith('+++ ')) {
      const path = line.slice(4).replace(/\t$/, '');
      current = path === '/dev/null' ? null : new Set();
      if (current) files.set(path, current);
    } else if (line.startsWith('@@ ')) {
      header = false;
      const [, start, count] = /\+(\d+)(?:,(\d+))?/.exec(line);
      for (let i = 0; i < Number(count ?? 1); i++) current?.add(Number(start) + i);
    }
  }
  return files;
}

function scan(cwd, base) {
  if (base.startsWith('-')) throw new Error(`not a ref: ${base}`);
  const run = (dir, ...args) => execFileSync('git', ['-c', 'core.quotePath=false', ...args], { cwd: dir, encoding: 'utf8', maxBuffer: 512 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'] });
  const dir = run(cwd, 'rev-parse', '--show-toplevel').trim();
  const from = run(dir, 'merge-base', base, 'HEAD').trim();
  const files = addedLines(run(dir, 'diff', '-U0', '--no-color', '--no-ext-diff', '--no-textconv', '--no-renames', '--no-prefix', from, '--'));
  // A name git has to quote, or a file whose attributes switch its diff off, has no usable patch: read all of it
  for (const path of run(dir, 'diff', '--name-only', '-z', '--no-renames', '--diff-filter=d', from, '--').split('\0').filter(Boolean)) if (!files.has(path)) files.set(path, null);
  for (const path of files.keys()) if (path.startsWith('"')) files.delete(path);
  const untracked = run(dir, 'ls-files', '--others', '--exclude-standard', '-z').split('\0').filter(Boolean);
  for (const path of untracked) files.set(path, null);
  const hits = [];
  const skipped = [];
  const longLines = [];
  for (const [path, added] of files) {
    const stat = lstatSync(join(dir, path), { throwIfNoEntry: false });
    if (!stat?.isFile()) continue;
    if (stat.size > MAX_FILE_BYTES) {
      if (!GENERATED.test(path)) skipped.push(path);
      continue;
    }
    const content = readFileSync(join(dir, path), 'utf8');
    if (content.includes('\0')) continue;
    const lines = content.split('\n');
    const numbers = added ?? new Set(lines.map((_, index) => index + 1));
    if (!GENERATED.test(path) && [...numbers].some((number) => lines[number - 1]?.length > MAX_LINE)) longLines.push(path);
    hits.push(...scanFile(path, content, numbers));
  }
  return { files: files.size, hits, longLines, skipped };
}

// eslint-disable-next-line no-control-regex -- a file name may carry control characters
const safe = (path) => path.replace(/[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u202A-\u202E\u2066-\u2069]/g, '?');

export function formatReport({ files, hits, longLines = [], skipped }) {
  const lines = [`diff risks: ${hits.length} in ${files} changed files`];
  const rules = Map.groupBy ? Map.groupBy(hits, (hit) => hit.rule) : hits.reduce((map, hit) => map.set(hit.rule, [...(map.get(hit.rule) ?? []), hit]), new Map());
  const order = (list) => (list.some((hit) => hit.level === 'suspicion' && !hit.local) ? 0 : 1);
  for (const [rule, list] of [...rules].sort(([, a], [, b]) => order(a) - order(b))) {
    lines.push(`${list[0].level.padEnd(9)}  ${rule}`);
    const sorted = list.toSorted((a, b) => Number(a.local) - Number(b.local));
    for (const hit of sorted.slice(0, MAX_PER_RULE)) lines.push(`  ${safe(hit.path)}:${hit.line}${hit.local ? ' (local)' : ''}  ${hit.text}`);
    if (list.length > MAX_PER_RULE) lines.push(`  … and ${list.length - MAX_PER_RULE} more: ${basename(process.argv[1] ?? 'check-diff-risks.mjs')} --json`);
  }
  for (const path of skipped) lines.push(`NOT CHECKED  ${safe(path)}: larger than 1 MB`);
  for (const path of longLines) lines.push(`NOT CHECKED  ${safe(path)}: lines longer than ${MAX_LINE} characters`);
  return lines.join('\n');
}

export function main(argv) {
  const args = { base: null, dir: process.cwd(), json: false };
  try {
    for (let i = 0; i < argv.length; i++) {
      const [name, inline] = argv[i].split(/=(.*)/s);
      if (name === '--help' || name === '-h') {
        console.log(HELP);
        return 0;
      }
      if (name === '--json') args.json = true;
      else if (name === '--base' || name === '--dir') args[name.slice(2)] = inline ?? argv[++i];
      else throw new Error(`unknown option ${name}`);
    }
    if (!args.base || !args.dir) throw new Error('--base is missing');
    const result = scan(args.dir, args.base);
    console.log(args.json ? JSON.stringify(result, null, 2) : formatReport(result));
    return result.hits.length > 0 ? 1 : 0;
  } catch (error) {
    console.error(`not answerable: ${(error.stderr || error.message || String(error)).toString().trim()}\n\n${HELP}`);
    return 3;
  }
}

const invokedDirectly = process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url);
if (invokedDirectly) process.exit(main(process.argv.slice(2)));
