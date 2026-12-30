// Offline tests for review-record.mjs: every case runs against a real throwaway repository.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { check, isCovered, isProse, parseArgs, write } from './review-record.mjs';

const SCRIPT = fileURLToPath(new URL('./review-record.mjs', import.meta.url));
const LINES = Array.from({ length: 40 }, (_, i) => `line ${i}`);

function repo(t) {
  const dir = mkdtempSync(join(tmpdir(), 'review-record-'));
  t.after(() => rmSync(dir, { force: true, maxRetries: 3, recursive: true }));
  const git = (...args) => execFileSync('git', args, { cwd: dir, encoding: 'utf8', stdio: 'pipe' }).trim();
  const put = (path, content) => {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), content);
  };
  const commit = (message) => {
    git('add', '-A');
    git('commit', '-qm', message);
    return git('rev-parse', 'HEAD');
  };
  git('init', '-q', '-b', 'dev');
  for (const [key, value] of [['user.email', 'a@test.com'], ['user.name', 'a'], ['commit.gpgsign', 'false'], ['core.autocrlf', 'false'], ['core.hooksPath', '/dev/null']]) git('config', key, value);
  put('a.ts', LINES.join('\n'));
  put('b.ts', 'b\n');
  commit('base');
  git('checkout', '-qb', 'feature/x');
  return { commit, dir, git, put };
}
const edit = (index, text) => LINES.with(index, text).join('\n');

test('no record: none; no change: empty', (t) => {
  const { commit, dir, put } = repo(t);
  assert.equal(check(dir, { base: 'dev' }).state, 'empty');
  put('a.ts', edit(5, 'x'));
  commit('change');
  const result = check(dir, { base: 'dev' });
  assert.equal(result.state, 'none');
  assert.deepEqual(result.unreviewed, ['a.ts']);
});

test('fixes the review left uncommitted and untracked files are covered once committed', (t) => {
  const { commit, dir, git, put } = repo(t);
  put('a.ts', edit(5, 'x'));
  commit('change');
  put('a.ts', edit(5, 'fixed by the review'));
  put('dir with space/ü.ts', 'new\n');
  git('rm', '-q', 'b.ts');
  write(dir, { base: 'dev' });
  commit('review fixes');
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
});

test('a later change is partial, names the file and the commit to review from; a review of the rest completes it', (t) => {
  const { commit, dir, put } = repo(t);
  put('a.ts', edit(5, 'x'));
  const reviewed = commit('change');
  write(dir, { base: 'dev' });
  put('a.ts', edit(5, 'later'));
  put('c.ts', 'c\n');
  commit('walk fix');
  const result = check(dir, { base: 'dev' });
  assert.deepEqual([result.state, result.reviewBase, result.unreviewed.sort()], ['partial', reviewed, ['a.ts', 'c.ts']]);
  write(dir, { base: result.reviewBase });
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
});

test('a review of only the last commit does not cover the ones before it', (t) => {
  const { commit, dir, put } = repo(t);
  put('a.ts', edit(5, 'never reviewed'));
  const first = commit('one');
  put('a.ts', edit(5, 'never reviewed').replace('line 30', 'reviewed'));
  commit('two');
  write(dir, { base: first });
  assert.equal(check(dir, { base: 'dev' }).state, 'none');
});

test('reviewed against main, shipped into dev: covered where both have the same file, not where dev is ahead', (t) => {
  const { commit, dir, git, put } = repo(t);
  git('branch', 'main', 'dev');
  git('checkout', '-q', 'dev');
  put('a.ts', edit(30, 'fix only on dev'));
  commit('dev is ahead');
  git('checkout', '-q', 'feature/x');
  git('rebase', '-q', 'dev');
  put('b.ts', 'changed\n');
  commit('change');
  write(dir, { base: 'main' });
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
  put('a.ts', edit(5, 'x'));
  commit('change that drops the fix');
  write(dir, { base: 'main' });
  assert.deepEqual(check(dir, { base: 'dev' }).unreviewed, ['a.ts']);
});

test('a moved line is a change, although the diff has the same lines', (t) => {
  const { commit, dir, put } = repo(t);
  put('a.ts', LINES.toSpliced(5, 0, 'guard();').join('\n'));
  commit('change');
  write(dir, { base: 'dev' });
  put('a.ts', LINES.toSpliced(25, 0, 'guard();').join('\n'));
  commit('moved');
  assert.equal(check(dir, { base: 'dev' }).state, 'partial');
});

test('rebase: covered when the base changed the file elsewhere, not covered next to the change', (t) => {
  const { commit, dir, git, put } = repo(t);
  put('a.ts', edit(5, 'x'));
  commit('change');
  write(dir, { base: 'dev' });
  git('checkout', '-q', 'dev');
  put('a.ts', edit(30, 'base moved on'));
  commit('base change');
  git('checkout', '-q', 'feature/x');
  git('rebase', '-q', 'dev');
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
  put('a.ts', LINES.with(5, 'x').with(30, 'base moved on').with(6, 'neighbour').join('\n'));
  commit('neighbour');
  assert.equal(check(dir, { base: 'dev' }).state, 'partial');
});

test('a changed binary file is never covered by its diff', (t) => {
  const { commit, dir, git, put } = repo(t);
  git('checkout', '-q', 'dev');
  put('i.png', Buffer.from([0, 1, 2]));
  commit('image');
  git('checkout', '-q', 'feature/x');
  git('rebase', '-q', 'dev');
  put('i.png', Buffer.from([0, 9, 9]));
  commit('image 2');
  write(dir, { base: 'dev' });
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
  put('i.png', Buffer.from([0, 7, 7]));
  commit('image 3');
  assert.equal(check(dir, { base: 'dev' }).unreviewed[0], 'i.png');
});

test('--exclude leaves a path unreviewed, records are shared by worktrees, a broken record proves nothing', (t) => {
  const { commit, dir, git, put } = repo(t);
  put('peer/a.ts', 'p\n');
  put('c.ts', 'c\n');
  commit('change');
  write(dir, { base: 'dev', exclude: ['./peer/'] });
  assert.deepEqual(check(dir, { base: 'dev' }).unreviewed, ['peer/a.ts']);
  const records = join(dir, '.git', 'lt-dev', 'reviews');
  writeFileSync(join(records, '0.json'), '{');
  const tree = join(dir, 'tree');
  git('worktree', 'add', '-q', '--detach', tree, 'feature/x');
  assert.deepEqual(check(tree, { base: 'dev' }).unreviewed, ['peer/a.ts']);
  assert.equal(readdirSync(records).filter((name) => name.endsWith('.tmp')).length, 0);
});

test('no-code: prose only, never agent instructions or a plugin repository', (t) => {
  const { commit, dir, put } = repo(t);
  put('docs/guide.md', 'text\n');
  commit('docs');
  assert.equal(check(dir, { base: 'dev' }).state, 'no-code');
  put('CLAUDE.md', 'rules\n');
  commit('rules');
  assert.equal(check(dir, { base: 'dev' }).state, 'none');
  assert.equal(isProse('commands/x.md', true), false);
  assert.equal(isProse('.claude/agents/x.md', false), false);
  assert.equal(isProse('public/robots.txt', false), false);
});

test('a branch that undoes what the base changed since the review is not covered', (t) => {
  const { commit, dir, git, put } = repo(t);
  put('a.ts', edit(5, 'x'));
  commit('change');
  write(dir, { base: 'dev' });
  git('checkout', '-q', 'dev');
  put('a.ts', LINES.with(5, 'security fix').with(30, 'guard()').join('\n'));
  commit('fix on the base');
  git('checkout', '-q', 'feature/x');
  git('reset', '-q', '--hard', 'dev');
  put('a.ts', edit(5, 'x'));
  commit('conflict solved with the whole file of the branch');
  assert.deepEqual(check(dir, { base: 'dev' }).unreviewed, ['a.ts']);
});

test('an old reviewed version on a new branch does not cover the way back to it', (t) => {
  const { commit, dir, git, put } = repo(t);
  put('a.ts', edit(5, 'x'));
  commit('change');
  write(dir, { base: 'dev' });
  git('checkout', '-q', 'dev');
  git('merge', '-q', '--no-ff', '--no-edit', 'feature/x');
  put('a.ts', LINES.with(5, 'x').with(30, 'hardened').join('\n'));
  commit('hardened');
  git('checkout', '-qb', 'feature/y');
  put('a.ts', edit(5, 'x'));
  commit('back');
  assert.equal(check(dir, { base: 'dev' }).state, 'none');
});

test('base merged into the branch: only a review of the whole range completes it', (t) => {
  const { commit, dir, git, put } = repo(t);
  put('a.ts', edit(5, 'x'));
  commit('change');
  write(dir, { base: 'dev' });
  git('checkout', '-q', 'dev');
  put('a.ts', edit(6, 'next to it'));
  commit('base change');
  git('checkout', '-q', 'feature/x');
  spawnSync('git', ['merge', '-q', 'dev'], { cwd: dir });
  put('a.ts', LINES.with(5, 'x').with(6, 'next to it').join('\n'));
  commit('merge');
  const result = check(dir, { base: 'dev' });
  assert.deepEqual([result.state, result.reviewBase], ['none', git('rev-parse', 'dev')]);
  write(dir, { base: result.reviewBase });
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
});

test('a reviewed file that drops out of the branch is named, until a review of the whole range', (t) => {
  const { commit, dir, put } = repo(t);
  put('b.ts', 'check admin\n');
  put('route.ts', 'admin route\n');
  commit('route and guard');
  write(dir, { base: 'dev' });
  put('b.ts', 'b\n');
  commit('guard gone');
  const result = check(dir, { base: 'dev' });
  assert.deepEqual([result.state, result.lost, result.unreviewed], ['partial', ['b.ts'], []]);
  write(dir, { base: result.reviewBase });
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
});

test('a file reviewed untracked: a note while it lies in the tree, lost when it is gone', (t) => {
  const { commit, dir, put } = repo(t);
  put('a.ts', edit(5, 'x'));
  commit('change');
  put('notes.ts', 'n\n');
  write(dir, { base: 'dev' });
  const there = check(dir, { base: 'dev' });
  assert.deepEqual([there.state, there.uncommitted], ['complete', ['notes.ts']]);
  rmSync(join(dir, 'notes.ts'));
  assert.deepEqual(check(dir, { base: 'dev' }).lost, ['notes.ts']);
});

test('merged elsewhere: a file the base took over as reviewed is not lost', (t) => {
  const { commit, dir, git, put } = repo(t);
  put('b.ts', 'split off\n');
  put('c.ts', 'c\n');
  commit('both');
  write(dir, { base: 'dev' });
  git('checkout', '-q', 'dev');
  put('b.ts', 'split off\n');
  commit('landed first');
  git('checkout', '-q', 'feature/x');
  git('rebase', '-q', 'dev');
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
});

test('an execute bit or a link instead of a file is a change', { skip: process.platform === 'win32' }, (t) => {
  const { commit, dir, put } = repo(t);
  chmodSync(join(dir, 'b.ts'), 0o755);
  commit('mode only');
  assert.equal(check(dir, { base: 'dev' }).state, 'none');
  put('link', 'b.ts');
  write(dir, { base: 'dev' });
  commit('file');
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
  rmSync(join(dir, 'link'));
  symlinkSync('b.ts', join(dir, 'link'));
  commit('same content, now a link');
  assert.deepEqual(check(dir, { base: 'dev' }).unreviewed, ['link']);
});

test('--exclude without a match records nothing', (t) => {
  const { dir, put } = repo(t);
  put('app/peer/p.ts', 'p\n');
  assert.throws(() => write(join(dir, 'app'), { base: 'dev', exclude: ['peer'] }), /matches no changed path/);
  assert.throws(() => readdirSync(join(dir, '.git', 'lt-dev', 'reviews')));
});

test('a rename in letter case and stored CRLF line endings are complete after a review', (t) => {
  const { commit, dir, git, put } = repo(t);
  git('mv', 'b.ts', 'B.ts');
  put('crlf.txt.ts', 'a\r\nb\r\n');
  commit('rename and CRLF');
  git('config', 'core.autocrlf', 'true');
  write(dir, { base: 'dev' });
  assert.equal(check(dir, { base: 'dev' }).state, 'complete');
});

test('a partly reviewed long branch asks git once per commit, not once per file', { skip: process.platform === 'win32' }, (t) => {
  const { commit, dir, git, put } = repo(t);
  const paths = Array.from({ length: 15 }, (_, i) => `f${i}.ts`);
  put('peer.ts', 'p\n');
  for (let round = 0; round < 6; round++) {
    for (const path of paths) put(path, `${path} ${round}\n`);
    commit(`round ${round}`);
  }
  write(dir, { base: 'dev', exclude: ['peer.ts'] });
  const trace = join(dir, '.git', 'trace');
  const { status } = spawnSync(process.execPath, [SCRIPT, 'check', '--base=dev'], { cwd: dir, env: { ...process.env, GIT_TRACE: trace } });
  assert.equal(status, 1);
  const calls = readFileSync(trace, 'utf8').split('\n').filter((line) => line.includes('built-in: git')).length;
  assert.ok(calls < 40, `${calls} git calls`);
  assert.equal(git('status', '--porcelain'), '');
});

test('a file name cannot steer the terminal', { skip: process.platform === 'win32' }, (t) => {
  const { commit, dir, put } = repo(t);
  put('x\u001b[2Jreview: complete\n.ts', 'x\n');
  commit('name');
  const { stdout } = spawnSync(process.execPath, [SCRIPT, 'check', '--base=dev'], { cwd: dir, encoding: 'utf8' });
  assert.equal(stdout.includes('\u001b'), false);
  assert.equal(stdout.trim().split('\n').length, 3);
});

test('isCovered follows a chain and ends on a circle', () => {
  assert.equal(isCovered([{ from: 'a', to: 'b' }, { from: 'b', to: 'c' }], 'a', 'c'), true);
  assert.equal(isCovered([{ from: 'c', to: 'b' }, { from: 'b', to: 'c' }], 'a', 'c'), false);
});

test('command line: exit codes and usage errors', (t) => {
  const { commit, dir, put } = repo(t);
  const run = (...args) => spawnSync(process.execPath, [SCRIPT, ...args], { cwd: dir, encoding: 'utf8' });
  put('a.ts', edit(5, 'x'));
  commit('change');
  assert.equal(run('check', '--base=dev').status, 1);
  assert.equal(run('write', '--base', 'dev').status, 0);
  assert.match(run('check', '--base=dev').stdout, /^review: complete \(1 of 1/);
  assert.equal(run('check', '--base=nowhere').status, 3);
  assert.equal(run('check', '--base=--output=x').status, 3);
  for (const argv of [['check'], ['delete'], ['check', '--base'], ['check', '--base=x', '--exclude=y']]) assert.throws(() => parseArgs(argv));
});
