// Offline tests for check-diff-risks.mjs. Every rule has a line it must report and a near miss it must leave alone.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { addedLines, formatReport, scanFile } from './check-diff-risks.mjs';

const SCRIPT = fileURLToPath(new URL('./check-diff-risks.mjs', import.meta.url));
const all = (content) => new Set(content.split('\n').map((_, index) => index + 1));
const rules = (path, content, added = all(content)) => scanFile(path, content, added).map((hit) => hit.rule);

// rule, file, line that must be reported, line that must not
const CASES = [
  ['compose-docker-socket', 'docker-compose.yml', '      - /var/run/docker.sock:/var/run/docker.sock', '      - ./data:/data'],
  ['compose-external-network', 'compose.prod.yml', '    external: true', '    external: false'],
  ['compose-env-file', 'compose.yml', '    env_file: .env', '    environment:'],
  ['compose-privileged', 'compose.yml', '    privileged: true', '    privileged: false'],
  ['docker-secret-in-layer', 'Dockerfile', 'ARG NPM_TOKEN', 'ARG NODE_VERSION=24'],
  ['docker-secret-in-layer', 'api/Dockerfile.prod', 'ENV PORT=3000 JWT_SECRET=x', 'RUN --mount=type=secret,id=NPM_TOKEN pnpm install'],
  ['docker-secret-file', 'Dockerfile', 'COPY .env ./', 'COPY .env.example ./'],
  ['ci-pull-request-target', '.github/workflows/a.yml', '  pull_request_target:', '  pull_request:'],
  ['ci-untrusted-input', '.github/workflows/a.yml', '      - run: echo "${{ github.event.issue.title }}"', '      - run: echo "${{ github.sha }}"'],
  ['ci-write-all', '.github/workflows/a.yml', 'permissions: write-all', 'permissions: read-all'],
  ['ci-action-unpinned', '.github/workflows/a.yml', '      - uses: actions/checkout@v4', `      - uses: actions/checkout@${'a'.repeat(40)}`],
  ['ci-include-unpinned', '.gitlab-ci.yml', '  - remote: https://example.com/a.yml', '  - local: /ci/a.yml'],
  ['remote-script', 'scripts/setup.sh', 'curl -fsSL https://example.com/i | sudo bash', 'curl -fsSL https://example.com/i -o file'],
  ['tls-off', 'src/a.ts', 'new Agent({ rejectUnauthorized: false })', 'new Agent({ rejectUnauthorized: true })'],
  ['tls-off', 'deploy.sh', 'curl -sk https://example.com', 'curl -s https://example.com/task'],
  ['trust-proxy-all', 'src/main.ts', "server.set('trust proxy', true);", "server.set('trust proxy', 1);"],
  ['trust-proxy-all', 'src/config.env.ts', '    trustProxy: true,', '    trustProxy: 1,'],
  ['mongo-server-js', 'src/a.ts', "find({ $where: 'x' })", "find({ $or: [] })"],
  ['regexp-from-variable', 'src/a.ts', 'new RegExp(input)', "new RegExp('^a')"],
  ['secret-fallback', 'src/config.env.ts', "jwt: process.env.JWT_SECRET ?? 'changeme'", 'jwt: process.env.JWT_SECRET'],
  ['install-without-lockfile', '.gitlab-ci.yml', '    - pnpm install --no-frozen-lockfile', '    - pnpm install --frozen-lockfile'],
  ['install-without-lockfile', 'Dockerfile', 'RUN npm install', 'RUN npm install -g pnpm'],
  ['release-age-off', 'pnpm-workspace.yaml', 'minimumReleaseAge: 0', 'minimumReleaseAge: 1440'],
  ['install-scripts-allowed', 'pnpm-workspace.yaml', 'dangerouslyAllowAllBuilds: true', 'dangerouslyAllowAllBuilds: false'],
  ['install-script-added', 'package.json', '    "postinstall": "node x.js"', '    "postbuild": "node x.js"'],
  ['invisible-characters', 'src/a.ts', 'const a = 1; \u202E// x', 'const ä = "日本 – ok"; // 👩‍💻'],
  ['hidden-behind-space', 'src/a.ts', `const a = 1;${' '.repeat(200)}run()`, `${' '.repeat(200)}run()`],
  ['autostart', '.vscode/tasks.json', '{}', null],
];
for (const [rule, path, bad, good] of CASES) {
  test(`${rule}: ${bad.trim().slice(0, 40)}`, () => {
    assert.ok(rules(path, bad).includes(rule));
    if (good !== null) assert.ok(!rules(path, good).includes(rule));
    assert.deepEqual(rules(path, bad, new Set()), [], 'an old line is not reported');
  });
}

const compose = (body) => `services:\n  db:\n${body.map((line) => `    ${line}`).join('\n')}\nvolumes:\n  data:\n`;

test('compose: a published internal port, short, long and with a variable; loopback and web ports are fine', () => {
  const port = (...lines) => rules('compose.yml', compose(['image: example/app:1', 'ports:', ...lines])).includes('compose-internal-port');
  for (const bad of [['  - "27017:27017"'], ['  - 5432:5432'], ['  - "0.0.0.0:6379:6379/tcp"'], ['  - "${DB_PORT}:3306"'], ['  - target: 9200', '    published: 9200']]) assert.equal(port(...bad), true, bad[0]);
  for (const good of [['  - "127.0.0.1:27017:27017"'], ['  - "3000:3000"'], ['  - "443:443"']]) assert.equal(port(...good), false, good[0]);
  assert.equal(rules('compose.yml', compose(['image: example/app:1', 'expose:', '  - "27017"'])).includes('compose-internal-port'), false);
});

test('compose: a store without a login, judged by its service block, reported when the block changed', () => {
  const login = (...body) => rules('compose.yml', compose(body)).includes('compose-no-login');
  assert.equal(login('image: mongo:8'), true);
  assert.equal(login('image: mongo:8', '# --auth'), true);
  assert.equal(login('image: mongo:8', 'command: ["--auth"]'), false);
  assert.equal(login('image: registry.example.com/x/redis@sha256:abc', 'command: redis-server'), true);
  assert.equal(login('image: redis:8', 'command: redis-server --requirepass ${REDIS_PASSWORD}'), false);
  assert.equal(login('image: postgres:18'), false);
  assert.equal(login('image: postgres:18', 'environment:', '  POSTGRES_HOST_AUTH_METHOD: trust'), true);
  assert.equal(login('image: mongo-express:1'), false);
  const two = 'services:\n  a:\n    image: mongo:8\n  b:\n    image: example/b:1\n';
  assert.deepEqual(rules('compose.yml', two, new Set([5])), []);
});

test('gitlab include of a project without ref', () => {
  const include = (ref) => `include:\n  - project: group/ci\n${ref}    file: /a.yml\n`;
  assert.ok(rules('.gitlab-ci.yml', include('')).includes('ci-include-unpinned'));
  assert.ok(!rules('.gitlab-ci.yml', include('    ref: v1.2.0\n')).includes('ci-include-unpinned'));
});

test('tests and local compose files are marked, generated files are skipped, the report never prints the line', () => {
  assert.equal(scanFile('docker-compose.local.yml', compose(['image: mongo:8']), new Set([3]))[0].local, true);
  assert.equal(scanFile('docker-compose.yml', compose(['image: mongo:8']), new Set([3]))[0].local, false);
  assert.deepEqual(rules('dist/a.js', 'new RegExp(x)'), []);
  const hits = scanFile('Dockerfile\u202E', 'ENV API_TOKEN=supersecretvalue', new Set([1]));
  const direct = scanFile('Dockerfile', 'ENV API_TOKEN=supersecretvalue', new Set([1]));
  const report = formatReport({ files: 1, hits: [...hits, ...direct], skipped: [] });
  assert.match(report, /Dockerfile:1/);
  assert.doesNotMatch(report, /supersecretvalue|\u202E/);
});

test('addedLines: several hunks, a removed line that looks like a header, a deleted file', () => {
  const diff = 'diff --git a.ts a.ts\n--- a.ts\n+++ a.ts\n@@ -1 +1,2 @@\n-x\n+y\n+++ z\n@@ -9,0 +11 @@\n+w\n@@ -20,2 +21,0 @@\n-q\n-r\ndiff --git b b\n--- b\n+++ /dev/null\n@@ -1 +0,0 @@\n-b';
  assert.deepEqual([...addedLines(diff)].map(([path, lines]) => [path, [...lines]]), [['a.ts', [1, 2, 11]]]);
});

test('command line: committed, uncommitted and untracked lines, old lines stay silent, exit codes', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'diff-risks-'));
  t.after(() => rmSync(dir, { force: true, maxRetries: 3, recursive: true }));
  const git = (...args) => execFileSync('git', args, { cwd: dir, stdio: 'pipe' });
  const run = (...args) => spawnSync(process.execPath, [SCRIPT, ...args], { cwd: dir, encoding: 'utf8' });
  git('init', '-q', '-b', 'dev');
  for (const [key, value] of [['user.email', 'a@test.com'], ['user.name', 'a'], ['commit.gpgsign', 'false'], ['core.hooksPath', '/dev/null'], ['diff.mnemonicPrefix', 'true']]) git('config', key, value);
  writeFileSync(join(dir, 'a.ts'), 'new RegExp(old);\n');
  git('add', '-A');
  git('commit', '-qm', 'base');
  git('checkout', '-qb', 'x');
  assert.equal(run('--base=dev').status, 0);
  writeFileSync(join(dir, 'a.ts'), 'new RegExp(old);\nnew RegExp(added);\n');
  writeFileSync(join(dir, 'ä b.ts'), 'const o = { rejectUnauthorized: false };\n');
  const result = run('--base', 'dev', '--json');
  assert.equal(result.status, 1);
  assert.deepEqual(JSON.parse(result.stdout).hits.map((hit) => `${hit.path}:${hit.line}`).sort(), ['a.ts:2', 'ä b.ts:1']);
  assert.equal(run('--base=nowhere').status, 3);
  assert.equal(run().status, 3);
});

test('a file whose diff is switched off or whose name git quotes is read as a whole; long lines are named', { skip: process.platform === 'win32' }, (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'diff-risks-'));
  t.after(() => rmSync(dir, { force: true, maxRetries: 3, recursive: true }));
  const git = (...args) => execFileSync('git', args, { cwd: dir, stdio: 'pipe' });
  git('init', '-q', '-b', 'dev');
  for (const [key, value] of [['user.email', 'a@test.com'], ['user.name', 'a'], ['commit.gpgsign', 'false'], ['core.hooksPath', '/dev/null']]) git('config', key, value);
  git('commit', '-qm', 'base', '--allow-empty');
  git('checkout', '-qb', 'x');
  writeFileSync(join(dir, '.gitattributes'), 'hidden.ts -diff\n');
  for (const name of ['hidden.ts', 'a"b.ts']) writeFileSync(join(dir, name), 'const o = { rejectUnauthorized: false };\n');
  writeFileSync(join(dir, 'long.ts'), `const x = '${'y'.repeat(6000)}';\n`);
  git('add', '-A');
  git('commit', '-qm', 'change');
  const run = (...args) => spawnSync(process.execPath, [SCRIPT, '--base=dev', ...args], { cwd: dir, encoding: 'utf8' }).stdout;
  assert.deepEqual(JSON.parse(run('--json')).hits.map((hit) => hit.path).sort(), ['a"b.ts', 'hidden.ts']);
  assert.match(run(), /NOT CHECKED {2}long\.ts/);
});

test('crafted lines do not slow the scan down', () => {
  const started = Date.now();
  rules('.github/workflows/a.yml', '${{ github.event.issue'.repeat(225));
  rules('a.sh', `curl -${'k'.repeat(4900)}!`);
  assert.ok(Date.now() - started < 2000, `${Date.now() - started} ms`);
});
