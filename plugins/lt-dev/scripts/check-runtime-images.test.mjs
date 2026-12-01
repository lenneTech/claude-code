// Offline tests for check-runtime-images.mjs. No network: release data comes from a
// fixture, registries from a stub.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

import {
  cachedResolver,
  compareVersions,
  craneReference,
  evaluateBun,
  evaluateEngines,
  evaluateEntry,
  evaluateNode,
  exitCodeOf,
  extractFromCi,
  extractFromCompose,
  extractFromDockerfile,
  fetchImageConfig,
  fetchImageConfigWithCrane,
  formatReport,
  kindOf,
  listWorkingTreeFiles,
  nodeLine,
  parseChallenge,
  parseImageRef,
  parseVersion,
  rangeBounds,
  runCheck,
  runtimeFromConfig,
  supportedNodeLines,
  tagVariant,
  toPosix,
  versionInTag,
} from './check-runtime-images.mjs';

const SCRIPT = fileURLToPath(new URL('./check-runtime-images.mjs', import.meta.url));
const TODAY = '2026-12-01';

const rel = (version, date, security = false) => ({ date, security, version: `v${version}` });
const DATA = {
  index: [
    rel('27.0.0-alpha.0', '2026-11-25'),
    rel('26.14.0', '2026-11-30'),
    rel('26.13.1', '2026-11-10', true),
    rel('26.12.1', '2026-10-21', true),
    rel('26.0.0', '2026-05-05'),
    rel('25.9.0', '2026-03-31'),
    rel('24.23.0', '2026-11-30'),
    rel('24.22.3', '2026-11-10', true),
    rel('24.22.1', '2026-10-20', true),
    rel('24.18.1', '2026-07-28', true),
    rel('24.18.0', '2026-06-23'),
    rel('23.11.1', '2025-05-14'),
    rel('22.23.5', '2026-11-11', true),
    rel('22.23.4', '2026-10-20', true),
    rel('22.15.0', '2025-04-23'),
    rel('20.20.2', '2026-03-24', true),
    rel('0.12.18', '2017-02-22'),
  ],
  schedule: {
    v20: { end: '2026-04-30', lts: '2023-10-24' },
    v22: { end: '2027-04-30', lts: '2024-10-29' },
    v23: { end: '2025-06-01' },
    v24: { end: '2028-04-30', lts: '2025-10-28' },
    v25: { end: '2026-06-01' },
    v26: { end: '2029-04-30', lts: '2026-10-28' },
    v27: { end: '2030-04-30', start: '2027-04-22' },
  },
};

const OLD_DIGEST = 'sha256:a0b9bf06e4e6193cf7a0f58816cc935ff8c2a908f81e6f1a95432d679c54fbfd';
const NEW_DIGEST = 'sha256:116b800c3754b440ee0aa3ed2f20f5bf3d99a554bfd9adeea09ea8017f6e85f5';

// ── Versions and references ──────────────────────────────────────────────────

test('parseVersion reads release, prefixed and suffixed versions', () => {
  assert.deepEqual(parseVersion('v24.18.0'), [24, 18, 0]);
  assert.deepEqual(parseVersion('26.13.0-r1'), [26, 13, 0]);
  assert.deepEqual(parseVersion('1.4.5-alpine'), [1, 4, 5]);
  assert.equal(parseVersion('24-alpine'), null);
  assert.ok(compareVersions('24.18.0', '24.22.1') < 0);
  assert.equal(compareVersions('v22.23.5', '22.23.5'), 0);
});

test('parseImageRef applies Docker Hub defaults and keeps tag and digest', () => {
  assert.deepEqual(parseImageRef(`node:24-alpine@${OLD_DIGEST}`), {
    digest: OLD_DIGEST,
    raw: `node:24-alpine@${OLD_DIGEST}`,
    registry: 'docker.io',
    repository: 'library/node',
    tag: '24-alpine',
  });
  const ghcr = parseImageRef('ghcr.io/Org/App:1.2.3');
  assert.equal(ghcr.registry, 'ghcr.io');
  assert.equal(ghcr.repository, 'org/app');
  const local = parseImageRef('localhost:5000/team/api');
  assert.equal(local.registry, 'localhost:5000');
  assert.equal(local.tag, null);
  assert.equal(parseImageRef('oven/bun:1-alpine').repository, 'oven/bun');
  assert.equal(parseImageRef('${CI_REGISTRY_IMAGE}/api:latest').unresolvable, true);
  assert.equal(parseImageRef('scratch').scratch, true);
});

test('tag helpers separate the version from the variant', () => {
  assert.deepEqual(versionInTag('24.22.3-alpine'), [24, 22, 3]);
  assert.equal(versionInTag('24-alpine'), null);
  assert.equal(tagVariant('24-alpine'), 'alpine');
  assert.equal(tagVariant('24.18.0-bookworm-slim'), 'bookworm-slim');
  assert.equal(tagVariant('lts-alpine'), 'alpine');
  assert.equal(tagVariant('24'), null);
  assert.equal(tagVariant('alpine'), null);
});

// ── Extraction ───────────────────────────────────────────────────────────────

test('Dockerfile: global ARG feeds FROM, the last stage chain is the runtime', () => {
  const entries = extractFromDockerfile(
    [
      `ARG NODE_IMAGE=node:24-alpine@${OLD_DIGEST}`,
      'FROM --platform=$BUILDPLATFORM ${NODE_IMAGE} AS base',
      'FROM base AS build',
      'RUN pnpm install \\',
      '  && pnpm build',
      'FROM node:22-alpine AS tools',
      'FROM base AS runner',
    ].join('\n'),
  );
  assert.deepEqual(entries, [
    { image: `node:24-alpine@${OLD_DIGEST}`, line: 2, role: 'runtime' },
    { image: 'node:22-alpine', line: 6, role: 'build' },
  ]);
});

test('Dockerfile: three stages pulling the image themselves, only the last runs', () => {
  const img = `node:24.22.3-alpine@${NEW_DIGEST}`;
  const entries = extractFromDockerfile(`FROM ${img} AS deps\nFROM ${img} AS build\n# comment\nFROM ${img} AS runner\n`);
  assert.deepEqual(
    entries.map((e) => [e.line, e.role]),
    [
      [1, 'build'],
      [2, 'build'],
      [4, 'runtime'],
    ],
  );
});

test('compose: image keys with line numbers, defaults of variables applied', () => {
  const entries = extractFromCompose('services:\n  n8n:\n    image: "n8nio/n8n:latest"\n  api:\n    image: ${API_IMAGE:-node:24-alpine}\n');
  assert.deepEqual(entries, [
    { image: 'n8nio/n8n:latest', line: 3, role: 'service' },
    { image: 'node:24-alpine', line: 5, role: 'service' },
  ]);
});

test('compose: a service that builds its image is read through its Dockerfile, not its image name', () => {
  const entries = extractFromCompose(
    ['services:', '  api:', '    build:', '      context: .', '    image: ${IMAGE_NAME}/api:latest', '  n8n:', '    image: n8nio/n8n:2.1.0', '    restart: always'].join('\n'),
  );
  assert.deepEqual(entries, [{ image: 'n8nio/n8n:2.1.0', line: 7, role: 'service' }]);
});

test('CI: GitLab image forms and services, GitHub container block counted once', () => {
  const gitlab = extractFromCi(
    [
      'default:',
      '  image: node:24-alpine',
      'build:',
      '  image:',
      '    name: oven/bun:1.3.14-alpine',
      '    entrypoint: [""]',
      '  services:',
      '    - mongo:7',
      '    - name: node:22-alpine',
      '      alias: legacy',
      '# image: node:18',
    ].join('\n'),
  );
  assert.deepEqual(
    gitlab.map((e) => [e.line, e.image]),
    [
      [2, 'node:24-alpine'],
      [5, 'oven/bun:1.3.14-alpine'],
      [8, 'mongo:7'],
      [9, 'node:22-alpine'],
    ],
  );
  const github = extractFromCi('jobs:\n  build:\n    container:\n      image: node:20-bookworm-slim\n  test:\n    container: node:22\n');
  assert.deepEqual(
    github.map((e) => [e.line, e.image]),
    [
      [4, 'node:20-bookworm-slim'],
      [6, 'node:22'],
    ],
  );
});

test('CI: GitHub service ports are no images, GitLab service options are skipped', () => {
  const github = extractFromCi(
    ['jobs:', '  test:', '    services:', '      mongodb:', '        image: mongo:7', '        ports:', '          - 27017:27017'].join('\n'),
  );
  assert.deepEqual(
    github.map((e) => e.image),
    ['mongo:7'],
  );
  const gitlab = extractFromCi(['test:', '  services:', '    - name: postgres:17', '      command:', '        - postgres', '    - redis:7'].join('\n'));
  assert.deepEqual(
    gitlab.map((e) => e.image),
    ['postgres:17', 'redis:7'],
  );
});

test('paths come back with / on every platform, and other checkouts are not walked', () => {
  assert.equal(toPosix('projects\\api\\Dockerfile', '\\'), 'projects/api/Dockerfile');
  assert.equal(toPosix('projects/api/Dockerfile', '/'), 'projects/api/Dockerfile');
  const dir = mkdtempSync(join(tmpdir(), 'runtime-walk-'));
  const put = (path, text) => {
    mkdirSync(join(dir, path, '..'), { recursive: true });
    writeFileSync(join(dir, path), text);
  };
  put('projects/api/Dockerfile', 'FROM node:24.22.3-alpine\n');
  put('.claude/worktrees/other-session/.git', 'gitdir: /somewhere/.git/worktrees/other-session\n');
  put('.claude/worktrees/other-session/projects/api/Dockerfile', 'FROM node:24.18.0-alpine\n');
  mkdirSync(join(dir, 'vendor-repo/.git'), { recursive: true });
  put('vendor-repo/Dockerfile', 'FROM node:20-alpine\n');
  assert.deepEqual(listWorkingTreeFiles(dir), ['projects/api/Dockerfile']);
});

test('kindOf picks Dockerfiles, compose files and CI configs only', () => {
  assert.equal(kindOf('projects/api/Dockerfile'), 'dockerfile');
  assert.equal(kindOf('Dockerfile.prod'), 'dockerfile');
  assert.equal(kindOf('app.dockerfile'), 'dockerfile');
  assert.equal(kindOf('docker-compose.prod.yml'), 'compose');
  assert.equal(kindOf('compose.yaml'), 'compose');
  assert.equal(kindOf('.gitlab-ci.yml'), 'ci');
  assert.equal(kindOf('.gitlab/ci/deploy.yml'), 'ci');
  assert.equal(kindOf('.github/workflows/test.yml'), 'ci');
  assert.equal(kindOf('package.json'), null);
  assert.equal(kindOf('docs/compose-guide.md'), null);
});

// ── Release data and verdicts ────────────────────────────────────────────────

test('nodeLine skips prereleases and treats lines missing from the schedule as end of life', () => {
  const l24 = nodeLine(24, DATA, TODAY);
  assert.equal(l24.newest, '24.23.0');
  assert.equal(l24.newestSecurity, '24.22.3');
  assert.equal(l24.eol, false);
  assert.equal(nodeLine(20, DATA, TODAY).eol, true);
  assert.equal(nodeLine(0, DATA, TODAY).eol, true);
  assert.equal(nodeLine(27, DATA, TODAY).known, false);
  assert.deepEqual(
    supportedNodeLines(DATA, TODAY).map((l) => l.major),
    [22, 24, 26],
  );
});

test('evaluateNode: below a known-exploited fix is urgent, with the target security release', () => {
  const v = evaluateNode('24.18.0', DATA, TODAY);
  assert.equal(v.level, 'urgent');
  assert.deepEqual(v.kev, ['CVE-2026-111497']);
  assert.equal(v.target, '24.22.3');
  assert.match(v.reasons.join('\n'), /misses 3 security release/);
});

test('evaluateNode: a missed security release without exploited CVE is action', () => {
  const v = evaluateNode('22.23.4', DATA, TODAY);
  assert.equal(v.level, 'action');
  assert.deepEqual(v.kev, []);
  assert.equal(v.target, '22.23.5');
});

test('evaluateNode: current, suffixed and end-of-life versions', () => {
  assert.equal(evaluateNode('24.22.3', DATA, TODAY).level, 'ok');
  assert.equal(evaluateNode('24.23.0', DATA, TODAY).level, 'ok');
  const n8n = evaluateNode('26.13.0-r1', DATA, TODAY);
  assert.equal(n8n.level, 'action');
  const eol = evaluateNode('20.20.2', DATA, TODAY);
  assert.equal(eol.level, 'urgent');
  assert.deepEqual(eol.kev, ['CVE-2026-111497']);
  assert.equal(eol.target, '26.13.1');
  assert.equal(evaluateNode('25.9.0', DATA, TODAY).level, 'urgent');
  assert.equal(evaluateNode('nonsense', DATA, TODAY).status, 'unknown');
});

test('evaluateBun: below the Brotli fix is urgent, current is ok', () => {
  const v = evaluateBun('1.3.14-alpine');
  assert.equal(v.level, 'urgent');
  assert.equal(v.target, '1.4.4');
  assert.equal(evaluateBun('1.4.5').level, 'ok');
});

test('evaluateEntry: build and CI images drop to info, a deployed floating tag is action', () => {
  const ref = parseImageRef('node:24-alpine');
  const ci = evaluateEntry({ ref: parseImageRef('node:20-alpine'), role: 'ci' }, { name: 'node', version: '20.20.2' }, DATA, TODAY);
  assert.equal(ci.level, 'info');
  const floating = evaluateEntry({ ref, role: 'runtime' }, { name: 'node', version: '24.23.0' }, DATA, TODAY);
  assert.equal(floating.level, 'action');
  assert.match(floating.notes.join(), /floating tag "24-alpine"/);
  const versioned = evaluateEntry({ ref: parseImageRef('node:24.22.3-alpine'), role: 'runtime' }, { name: 'node', version: '24.22.3' }, DATA, TODAY);
  assert.equal(versioned.level, 'ok');
  const unreadablePin = evaluateEntry({ ref: parseImageRef(`node:24-alpine@${NEW_DIGEST}`), role: 'runtime' }, { name: 'node', version: '24.22.3' }, DATA, TODAY);
  assert.equal(unreadablePin.level, 'info');
  assert.match(unreadablePin.notes.join(), /without a version in the tag/);
});

// ── engines.node ─────────────────────────────────────────────────────────────

test('rangeBounds understands the comparators package.json uses', () => {
  assert.deepEqual(rangeBounds('>= 22.15'), { hi: [Infinity, 0, 0], lo: [22, 15, 0] });
  assert.deepEqual(rangeBounds('^24.22.3'), { hi: [25, 0, 0], lo: [24, 22, 3] });
  assert.deepEqual(rangeBounds('~22.23'), { hi: [22, 24, 0], lo: [22, 23, 0] });
  assert.deepEqual(rangeBounds('>=20 <23'), { hi: [23, 0, 0], lo: [20, 0, 0] });
  assert.deepEqual(rangeBounds('22.x'), { hi: [23, 0, 0], lo: [22, 0, 0] });
  assert.equal(rangeBounds('latest'), null);
});

test('evaluateEngines: an old floor admits vulnerable and end-of-life lines', () => {
  const e = evaluateEngines('>= 22.15', DATA, TODAY);
  assert.equal(e.status, 'below-minimum');
  assert.equal(e.suggested, '^22.23.5 || ^24.22.3 || >=26.13.1');
  assert.match(e.violations.join('\n'), /admits 22\.15\.0, below the security minimum 22\.23\.5/);
  assert.match(e.violations.join('\n'), /end-of-life line\(s\) 23, 25/);
});

test('evaluateEngines: the security minimum passes, a higher floor keeps its lines', () => {
  assert.equal(evaluateEngines('^22.23.5 || ^24.22.3 || >=26.13.1', DATA, TODAY).status, 'current');
  assert.equal(evaluateEngines('>=24', DATA, TODAY).suggested, '^24.22.3 || >=26.13.1');
  assert.equal(evaluateEngines('node lts', DATA, TODAY).status, 'unparsed');
});

// ── Registry ─────────────────────────────────────────────────────────────────

test('parseChallenge reads a Bearer challenge', () => {
  assert.deepEqual(parseChallenge('Bearer realm="https://auth.docker.io/token",service="registry.docker.io",scope="repository:library/node:pull"'), {
    realm: 'https://auth.docker.io/token',
    scope: 'repository:library/node:pull',
    service: 'registry.docker.io',
  });
  assert.equal(parseChallenge('Basic realm="x"'), null);
});

test('fetchImageConfig follows the token challenge and narrows an index to linux/amd64', async () => {
  const calls = [];
  const json = (body, headers = {}) => ({ headers: new Headers(headers), json: async () => body, ok: true, status: 200 });
  const fakeFetch = async (url, opts = {}) => {
    calls.push([url, opts.headers?.Authorization ?? null]);
    if (url.startsWith('https://auth.docker.io/token')) return json({ token: 'T' });
    if (!opts.headers?.Authorization)
      return {
        headers: new Headers({ 'www-authenticate': 'Bearer realm="https://auth.docker.io/token",service="registry.docker.io",scope="repository:library/node:pull"' }),
        ok: false,
        status: 401,
      };
    if (url.endsWith(`/manifests/${OLD_DIGEST}`))
      return json(
        {
          manifests: [
            { digest: 'sha256:arm', platform: { architecture: 'arm64', os: 'linux' } },
            { digest: 'sha256:amd', platform: { architecture: 'amd64', os: 'linux' } },
          ],
        },
        { 'docker-content-digest': OLD_DIGEST },
      );
    if (url.endsWith('/manifests/sha256:amd')) return json({ config: { digest: 'sha256:cfg' } });
    if (url.endsWith('/blobs/sha256:cfg')) return json({ config: { Env: ['PATH=/usr/bin', 'NODE_VERSION=24.18.0'], Labels: {} } });
    return { headers: new Headers(), ok: false, status: 404 };
  };
  const cfg = await fetchImageConfig(parseImageRef(`node:24-alpine@${OLD_DIGEST}`), fakeFetch);
  assert.equal(cfg.digest, OLD_DIGEST);
  assert.equal(cfg.env.NODE_VERSION, '24.18.0');
  assert.equal(runtimeFromConfig(cfg).version, '24.18.0');
  assert.ok(calls.some(([u]) => u.startsWith('https://auth.docker.io/token?service=registry.docker.io&scope=repository')));
  assert.ok(calls.every(([u]) => !u.includes('sha256:arm')));
});

test('crane fallback: digest references stay by digest, a tag gets its digest from crane', () => {
  assert.equal(craneReference(parseImageRef(`node:24-alpine@${OLD_DIGEST}`)), `node@${OLD_DIGEST}`);
  assert.equal(craneReference(parseImageRef('ghcr.io/org/app:1.2.3')), 'ghcr.io/org/app:1.2.3');
  const calls = [];
  const run = (cmd, args) => {
    calls.push([cmd, ...args].join(' '));
    if (args[0] === 'digest') return `${NEW_DIGEST}\n`;
    return JSON.stringify({ config: { Env: ['NODE_VERSION=24.22.3'], Labels: {} } });
  };
  const got = fetchImageConfigWithCrane(parseImageRef('node:24.22.3-alpine'), run);
  assert.equal(got.digest, NEW_DIGEST);
  assert.equal(got.env.NODE_VERSION, '24.22.3');
  assert.deepEqual(calls, ['crane digest node:24.22.3-alpine', 'crane config node:24.22.3-alpine --platform linux/amd64']);
});

test('cachedResolver keeps digests for good and tags for six hours, and stores only runtime fields', async () => {
  const path = join(mkdtempSync(join(tmpdir(), 'runtime-cache-')), 'sub', 'cache.json');
  let calls = 0;
  let clock = 0;
  const base = async (ref) => {
    calls++;
    return { digest: ref.digest ?? NEW_DIGEST, env: { NODE_VERSION: '24.22.3', PATH: '/bin' }, labels: { other: 'x' } };
  };
  const r1 = cachedResolver(base, path, () => clock);
  await r1(parseImageRef(`node:24-alpine@${OLD_DIGEST}`));
  await r1(parseImageRef('node:24-alpine'));
  r1.save();
  assert.equal(calls, 2);
  const stored = JSON.parse(readFileSync(path, 'utf8'));
  assert.deepEqual(stored[`docker.io/library/node@${OLD_DIGEST}`].env, { NODE_VERSION: '24.22.3' });
  clock = 7 * 60 * 60 * 1000;
  const r2 = cachedResolver(base, path, () => clock);
  assert.equal((await r2(parseImageRef(`node:24-alpine@${OLD_DIGEST}`))).env.NODE_VERSION, '24.22.3');
  assert.equal(calls, 2, 'a digest is answered from the cache');
  await r2(parseImageRef('node:24-alpine'));
  assert.equal(calls, 3, 'a tag older than six hours is asked again');
  const untouched = join(mkdtempSync(join(tmpdir(), 'runtime-cache-')), 'c.json');
  cachedResolver(base, untouched).save();
  assert.equal(existsSync(untouched), false, 'nothing resolved, nothing written');
});

test('runtimeFromConfig: Node env, Bun label, Deno env, none', () => {
  assert.deepEqual(runtimeFromConfig({ env: { NODE_VERSION: '26.13.0-r1' } }), { name: 'node', version: '26.13.0-r1' });
  assert.deepEqual(
    runtimeFromConfig({ env: {}, labels: { 'org.opencontainers.image.source': 'https://github.com/oven-sh/bun', 'org.opencontainers.image.version': '1.4.5-alpine' } }),
    { name: 'bun', version: '1.4.5-alpine' },
  );
  assert.deepEqual(runtimeFromConfig({ env: { DENO_VERSION: '2.9.8' } }), { name: 'deno', version: '2.9.8' });
  assert.equal(runtimeFromConfig({ env: { PG_VERSION: '17' } }), null);
});

test('exitCodeOf: findings win, an unread deployed image is 3, everything read and fine is 0', () => {
  assert.equal(exitCodeOf('urgent', 2), 2);
  assert.equal(exitCodeOf('action', 1), 1);
  assert.equal(exitCodeOf('info', 1), 3);
  assert.equal(exitCodeOf('ok', 0), 0);
});

// ── Whole check ──────────────────────────────────────────────────────────────

const STUB_VERSIONS = {
  [`node:24-alpine@${OLD_DIGEST}`]: { digest: OLD_DIGEST, env: { NODE_VERSION: '24.18.0' } },
  [`node:24.22.3-alpine@${NEW_DIGEST}`]: { digest: NEW_DIGEST, env: { NODE_VERSION: '24.22.3' } },
  'node:24.22.3-alpine': { digest: NEW_DIGEST, env: { NODE_VERSION: '24.22.3' } },
  'n8nio/n8n:latest': { digest: 'sha256:n8n', env: { NODE_VERSION: '26.13.0-r1' } },
};
const failingResolve = async () => {
  throw new Error('registry-1.docker.io answered 429');
};
const stubResolve = async (ref) => {
  if (ref.repository === 'library/mongo') throw new Error('mongo must be skipped');
  const hit = STUB_VERSIONS[ref.raw];
  if (!hit) throw new Error(`unknown ${ref.raw}`);
  return { labels: {}, ...hit };
};

function repoWith(files) {
  const dir = mkdtempSync(join(tmpdir(), 'runtime-images-'));
  for (const [path, text] of Object.entries(files)) {
    mkdirSync(join(dir, path, '..'), { recursive: true });
    writeFileSync(join(dir, path), text);
  }
  return dir;
}

const gitIn = (dir, ...args) => execFileSync('git', ['-C', dir, ...args], { stdio: 'ignore' });

test('runCheck: urgent runtime with fix reference, third-party app, engines, branch read from git', async () => {
  const dir = repoWith({
    'docker-compose.yml': 'services:\n  n8n:\n    image: n8nio/n8n:latest\n  db:\n    image: mongo:7\n',
    'projects/api/Dockerfile': `FROM node:24-alpine@${OLD_DIGEST} AS build\nFROM node:24-alpine@${OLD_DIGEST} AS runner\n`,
    'projects/api/package.json': JSON.stringify({ engines: { node: '>= 22.15' } }),
  });
  gitIn(dir, 'init', '-q', '-b', 'main');
  gitIn(dir, '-c', 'user.email=t@test.com', '-c', 'user.name=t', 'add', '-A');
  gitIn(dir, '-c', 'user.email=t@test.com', '-c', 'user.name=t', 'commit', '-qm', 'old image');
  writeFileSync(join(dir, 'projects/api/Dockerfile'), `FROM node:24.22.3-alpine@${NEW_DIGEST} AS runner\n`);
  const report = await runCheck({ data: DATA, refs: ['main'], resolveImage: stubResolve, root: dir, today: TODAY });
  // The working tree is at action (n8n); the branch still carries the urgent runtime and sets the level.
  assert.equal(report.level, 'urgent');
  const tree = report.results.find((r) => r.source === 'working tree').entries;
  assert.deepEqual(
    tree.map((e) => [e.path, e.level]).sort(),
    [
      ['docker-compose.yml', 'action'],
      ['projects/api/Dockerfile', 'ok'],
    ],
  );
  const main = report.results.find((r) => r.source === 'main').entries;
  const runner = main.find((e) => e.role === 'runtime');
  assert.equal(runner.level, 'urgent');
  assert.equal(runner.fix, `node:24.22.3-alpine@${NEW_DIGEST}`);
  assert.equal(main.find((e) => e.role === 'build').level, 'info');
  assert.equal(report.engines[0].status, 'below-minimum');
  const text = formatReport(report);
  assert.match(text, /## main\nURGENT projects\/api\/Dockerfile:2 \[runtime\]/);
  assert.match(text, /## known-exploited advisories met above\nCVE-2026-111497/);
  assert.doesNotMatch(text, /mongo/);
});

test('runCheck: an unread digest never reads as current from its tag, and a vulnerable tag still counts', async () => {
  const dir = repoWith({
    'api/Dockerfile': `FROM node:24.22.3-alpine@${OLD_DIGEST} AS runner\n`,
    'old/Dockerfile': `FROM node:24.18.0-alpine@${OLD_DIGEST} AS runner\n`,
  });
  const report = await runCheck({ data: DATA, resolveImage: failingResolve, root: dir, today: TODAY });
  const [api, old] = ['api/Dockerfile', 'old/Dockerfile'].map((p) => report.results[0].entries.find((e) => e.path === p));
  assert.equal(api.status, 'unresolved');
  assert.equal(api.level, 'info');
  assert.match(api.notes.join(), /the digest decides what runs/);
  assert.equal(old.status, 'unresolved');
  assert.equal(old.level, 'urgent');
  assert.deepEqual(old.kev, ['CVE-2026-111497']);
  assert.equal(report.blind, 2);
  assert.match(formatReport(report), /not checked: 2 image reference\(s\)[^\n]*2 of them deployed/);
});

test('runCheck: a current runtime on a floating tag or an unreadable pin gets the pin to write', async () => {
  const dir = repoWith({
    'a/Dockerfile': 'FROM node:24-alpine AS runner\n',
    'b/Dockerfile': `FROM node:24-alpine@${NEW_DIGEST} AS runner\n`,
  });
  const versions = {
    'node:24-alpine': { digest: 'sha256:moving', env: { NODE_VERSION: '24.23.0' } },
    'node:24.23.0-alpine': { digest: 'sha256:pinned', env: { NODE_VERSION: '24.23.0' } },
    [`node:24-alpine@${NEW_DIGEST}`]: { digest: NEW_DIGEST, env: { NODE_VERSION: '24.22.3' } },
  };
  const resolve = async (ref) => {
    if (!versions[ref.raw]) throw new Error(`unknown ${ref.raw}`);
    return { labels: {}, ...versions[ref.raw] };
  };
  const report = await runCheck({ data: DATA, resolveImage: resolve, root: dir, today: TODAY });
  const [a, b] = ['a/Dockerfile', 'b/Dockerfile'].map((p) => report.results[0].entries.find((e) => e.path === p));
  assert.equal(a.level, 'action');
  assert.equal(a.fix, 'node:24.23.0-alpine@sha256:pinned');
  assert.equal(b.level, 'info');
  assert.equal(b.fix, `node:24.22.3-alpine@${NEW_DIGEST}`);
  assert.equal(report.blind, 0);
});

test('CLI: offline data and tag versions give exit 2 for a vulnerable runtime, 3 without data', () => {
  const data = mkdtempSync(join(tmpdir(), 'runtime-data-'));
  writeFileSync(join(data, 'index.json'), JSON.stringify(DATA.index));
  writeFileSync(join(data, 'schedule.json'), JSON.stringify(DATA.schedule));
  const dir = repoWith({ Dockerfile: 'FROM node:24.18.0-alpine\n' });
  const run = (args) => spawnSync(process.execPath, [SCRIPT, ...args], { encoding: 'utf8' });
  const vulnerable = run(['--dir', dir, '--data', data, '--no-registry', '--today', TODAY]);
  assert.equal(vulnerable.status, 2, vulnerable.stderr);
  assert.match(vulnerable.stdout, /URGENT Dockerfile:1 \[runtime\] node:24\.18\.0-alpine -> node 24\.18\.0 \(from the tag, not resolved\)/);
  const json = JSON.parse(run(['--dir', dir, '--data', data, '--no-registry', '--today', TODAY, '--json']).stdout);
  assert.equal(json.level, 'urgent');
  assert.equal(run(['--dir', dir, '--data', join(data, 'missing'), '--no-registry']).status, 3);
  assert.equal(run(['--help']).status, 0);
  assert.equal(run(['--bogus']).status, 3);
  const pinned = repoWith({ Dockerfile: `FROM node:24-alpine@${OLD_DIGEST} AS runner\n` });
  const blind = run(['--dir', pinned, '--data', data, '--no-registry', '--today', TODAY]);
  assert.equal(blind.status, 3, 'a deployed image nobody could read is not a pass');
  assert.match(blind.stdout, /not checked: 1 image reference/);
  gitIn(pinned, 'init', '-q');
  assert.equal(run(['--dir', pinned, '--data', data, '--no-registry', '--today', TODAY, '--ref', 'origin/nope']).status, 3);
});
