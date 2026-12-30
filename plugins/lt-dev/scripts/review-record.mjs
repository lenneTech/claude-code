#!/usr/bin/env node
// review-record.mjs
//
// Remembers which content /lt-dev:review has covered, and answers later whether a branch still consists of it.
//
//   write  records every file of the reviewed range as it is in the working tree now (the review's fixes included)
//   check  compares the committed branch with these records
//
// A commit SHA cannot carry that answer: the review runs before its fixes are committed, and a rebase or an amend gives
// every commit a new SHA. So a record holds content. A file counts as reviewed when a chain of records leads from its
// version in the base to its version in the branch (a second review over the later changes extends the chain), or, after
// a rebase onto a base that changed the same file, when its diff is the reviewed one, context lines included.
// A reviewed file that is no longer part of the branch counts as not reviewed too: the guard that went missing after the
// review. Everything else counts as not reviewed as well; the script never guesses in the other direction.
//
// The records stay in this clone, in `<git dir>/lt-dev/reviews/`, shared by its worktrees and never committed. On
// another machine `check` answers `none`. A record states that a review ran here; it is a memory aid, not a signature.
//
// Exit codes: 0 complete, no-code or empty · 1 partial or none · 3 not answerable (no git repository, unknown ref, usage).
//
// Dependency-free (Node >= 20).

import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { lstatSync, mkdirSync, readdirSync, readFileSync, readlinkSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const KEEP_RECORDS = 200;
const MAX_COMMITS = 50;
const NONE = /^0+$/;

const HELP = `review-record.mjs: which content has /lt-dev:review covered?

Usage: node review-record.mjs write --base <ref> [--exclude <path>]... [--dir <repo>]
       node review-record.mjs check --base <ref> [--dir <repo>] [--json]

  write      after a review with no open Critical or High finding: record the reviewed range, from the merge base with
             <ref> to the working tree, untracked files included
  check      is every file the branch (HEAD) changes against <ref> recorded? Uncommitted changes are not looked at
  --exclude  a file or directory of the range the review did not cover (another session's unfinished work), relative to
             the repository root; one that matches no changed path is an error, and nothing is recorded

check prints \`review:\` complete | partial | none | no-code | empty, the files no review covered or that were lost since, and \`review-base:\`,
the newest commit of the branch that is still completely covered: /lt-dev:review --base=<it> reviews only the rest.`;

function git(dir, args, input) {
  return execFileSync('git', ['-c', 'core.quotePath=false', ...args], {
    cwd: dir,
    encoding: 'utf8',
    input,
    maxBuffer: 512 * 1024 * 1024,
    stdio: ['pipe', 'pipe', 'pipe'],
  });
}

function mergeBase(dir, ref, head = 'HEAD') {
  if (ref.startsWith('-')) throw new Error(`not a ref: ${ref}`);
  return git(dir, ['merge-base', ref, head]).trim();
}

/**
 * path -> { from, to } between a commit and another one, or the working tree when `target` is null. A version is
 * `<mode> <object id>`, because an execute bit or a file turned into a link is a change as well; null when there is none.
 */
function changes(dir, base, target) {
  const parts = git(dir, ['diff', '--raw', '-z', '--no-renames', '--ignore-submodules=none', '--abbrev=64', base, ...(target ? [target] : []), '--']).split('\0');
  const files = new Map();
  const onDisk = [];
  for (let i = 0; i + 1 < parts.length; i += 2) {
    const [modeFrom, modeTo, from, to, status] = parts[i].slice(1).split(' ');
    files.set(parts[i + 1], { from: NONE.test(from) ? null : `${modeFrom} ${from}`, to: NONE.test(to) ? null : `${modeTo} ${to}` });
    // No id although the file is there: the working tree differs from the index. Any other answer of git stays as it is,
    // because the disk may know the old name of a renamed file or other line endings
    if (!target && status !== 'D' && NONE.test(to)) onDisk.push([parts[i + 1], modeTo]);
  }
  if (target) return files;
  for (const path of git(dir, ['ls-files', '--others', '--exclude-standard', '-z']).split('\0').filter(Boolean)) {
    if (files.get(path)?.to) continue;
    files.set(path, { from: files.get(path)?.from ?? null, to: null });
    onDisk.push([path, null]);
  }
  for (const [path, version] of versionsOnDisk(dir, onDisk)) files.get(path).to = version;
  return files;
}

/** path -> the version git would store for what is on disk, null when it is gone. `mode` is git's own answer if it has one */
function versionsOnDisk(dir, entries) {
  const versions = new Map();
  const plain = [];
  for (const [path, mode] of entries) {
    const stat = lstatSync(join(dir, path), { throwIfNoEntry: false });
    if (stat?.isSymbolicLink()) versions.set(path, `120000 ${git(dir, ['hash-object', '--stdin'], readlinkSync(join(dir, path))).trim()}`);
    else if (stat?.isDirectory()) versions.set(path, submoduleVersion(join(dir, path)));
    else if (!stat?.isFile()) versions.set(path, null);
    else plain.push([path, mode ?? (stat.mode & 0o100 ? '100755' : '100644')]);
  }
  // One call for all of them; a line break in a name does not fit into its list
  const listed = plain.filter(([path]) => !/[\r\n]/.test(path));
  const ids = listed.length === 0 ? [] : git(dir, ['hash-object', '--stdin-paths'], `${listed.map(([path]) => path).join('\n')}\n`).trim().split('\n');
  for (const [index, [path, mode]] of listed.entries()) versions.set(path, `${mode} ${ids[index]}`);
  for (const [path, mode] of plain) if (!versions.has(path)) versions.set(path, `${mode} ${git(dir, ['hash-object', '--', path]).trim()}`);
  return versions;
}

function submoduleVersion(dir) {
  try {
    return `160000 ${git(dir, ['rev-parse', 'HEAD']).trim()}`;
  } catch {
    return null;
  }
}

/** Hash of a file's diff without line numbers; null where a diff says nothing (new, deleted or binary file) */
function patchHash(dir, base, target, path) {
  const diff = git(dir, ['diff', '--no-renames', '--no-color', '--no-ext-diff', '--no-textconv', '-U3', base, ...(target ? [target] : []), '--', `:(top,literal)${path}`]);
  const start = diff.indexOf('\n@@ ');
  if (start < 0 || /^(new file|deleted file) mode/m.test(diff.slice(0, start))) return null;
  return createHash('sha256').update(diff.slice(start + 1).replace(/^@@ .*$/gm, '@@')).digest('hex');
}

function recordsDir(dir) {
  return join(resolve(dir, git(dir, ['rev-parse', '--git-common-dir']).trim()), 'lt-dev', 'reviews');
}

export function readRecords(directory) {
  let names = [];
  try {
    names = readdirSync(directory).filter((name) => name.endsWith('.json')).sort();
  } catch {
    return [];
  }
  return names.flatMap((name) => {
    try {
      const record = JSON.parse(readFileSync(join(directory, name), 'utf8'));
      return Array.isArray(record.files) ? [record] : [];
    } catch {
      return []; // an unreadable record proves nothing
    }
  });
}

/**
 * Does a chain of reviewed steps lead from `from` to `to`? It has to start at exactly the base's version: a review against
 * an older base, or against main instead of dev, never showed what the branch undoes of the changes made since.
 */
export function isCovered(steps, from, to) {
  const seen = new Set();
  const queue = [to];
  while (queue.length > 0) {
    const current = queue.pop();
    if (current === from) return true;
    if (seen.has(current)) continue;
    seen.add(current);
    for (const step of steps) if (step.to === current) queue.push(step.from);
  }
  return false;
}

/** Only prose for people. Markdown that steers an agent, or that is a plugin's product, is code here. */
export function isProse(path, pluginRepository) {
  if (pluginRepository || !/\.(md|txt)$/i.test(path)) return false;
  return !/(^|\/)(\.claude|\.github|\.cursor)\//.test(path) && !/(^|\/)(CLAUDE|AGENTS|GEMINI|SKILL)(\.local)?\.md$/i.test(path) && !/(^|\/)robots\.txt$|(^|\/)public\//i.test(path);
}

export function write(cwd, { base, exclude = [] }, now = new Date()) {
  const dir = git(cwd, ['rev-parse', '--show-toplevel']).trim();
  const from = mergeBase(dir, base);
  const left = exclude.map((path) => path.replace(/^\.\//, '').replace(/\/+$/, ''));
  const inside = (path, prefix) => path === prefix || path.startsWith(`${prefix}/`);
  const range = [...changes(dir, from, null)].filter(([, file]) => file.from !== file.to);
  const unknown = left.filter((prefix) => !range.some(([path]) => inside(path, prefix)));
  if (unknown.length > 0) throw new Error(`--exclude matches no changed path (relative to the repository root): ${unknown.join(', ')}`);
  const files = [];
  for (const [path, file] of range) {
    if (left.some((prefix) => inside(path, prefix))) continue;
    files.push({ from: file.from, patch: file.from && file.to ? patchHash(dir, from, null, path) : null, path, to: file.to });
  }
  const directory = recordsDir(dir);
  mkdirSync(directory, { recursive: true });
  const name = `${now.toISOString().replace(/[:.]/g, '-')}-${process.pid}.json`;
  const temporary = join(directory, `.${name}.tmp`);
  writeFileSync(temporary, JSON.stringify({ at: now.toISOString(), base: from, branch: branchOf(dir), files }));
  renameSync(temporary, join(directory, name));
  for (const old of readdirSync(directory).filter((entry) => entry.endsWith('.json')).sort().slice(0, -KEEP_RECORDS)) rmSync(join(directory, old));
  return { base: from, files: files.map((file) => file.path) };
}

/** Empty on a detached HEAD */
function branchOf(dir) {
  return git(dir, ['branch', '--show-current']).trim();
}

/** `<mode> <object id>` of a path in a commit, null when it is not there */
function versionAt(dir, commit, path) {
  const [entry] = git(dir, ['ls-tree', '-z', '--full-tree', commit, '--', `:(top,literal)${path}`]).split('\0');
  const [mode, , id] = entry.split(/[ \t]/);
  return id ? `${mode} ${id}` : null;
}

function isAncestor(dir, commit, of) {
  if (!/^[0-9a-f]{40,64}$/.test(commit ?? '')) return false;
  try {
    git(dir, ['merge-base', '--is-ancestor', commit, of]);
    return true;
  } catch {
    return false; // also when the commit is gone
  }
}

const modes = ({ from, to }) => `${from?.split(' ')[0]} ${to?.split(' ')[0]}`;

/** `first`: one open file is enough of an answer */
function uncovered(dir, base, commit, steps, first = false) {
  const from = mergeBase(dir, base, commit);
  const open = [];
  const all = [...changes(dir, from, commit)].filter(([, file]) => file.from !== file.to);
  for (const [path, file] of all) {
    if (first && open.length > 0) break;
    const recorded = steps.get(path) ?? [];
    if (isCovered(recorded, file.from, file.to)) continue;
    // Only where the base itself moved: on the same base the chain above has already given the exact answer. Each hash is a
    // git call, and on a long branch hundreds of needless ones ran into the command timeout
    const candidates = recorded.filter((step) => step.patch && step.from !== file.from && modes(step) === modes(file));
    const patch = candidates.length > 0 && file.from && file.to ? patchHash(dir, from, commit, path) : null;
    if (!patch || !candidates.some((step) => step.patch === patch)) open.push(path);
  }
  return { all: all.map(([path]) => path), from, open };
}

/**
 * Files a review of this branch covered and that the branch no longer changes: `lost` went back to the base's version,
 * `uncommitted` still lies in the working tree as reviewed. A later review of the whole range replaces the earlier ones.
 */
function missing(dir, records, from, changed) {
  const branch = branchOf(dir);
  const expected = new Map();
  for (const record of branch ? records.filter((entry) => entry.branch === branch) : []) {
    if (isAncestor(dir, record.base, from)) expected.clear();
    for (const file of record.files) expected.set(file.path, file.to);
  }
  const gone = [...expected].filter(([path, version]) => !changed.has(path) && versionAt(dir, 'HEAD', path) !== version).map(([path]) => path);
  const inTree = changes(dir, 'HEAD', null);
  const uncommitted = gone.filter((path) => inTree.has(path) && inTree.get(path).to === expected.get(path));
  return { lost: gone.filter((path) => !uncommitted.includes(path)), uncommitted };
}

export function check(cwd, { base }) {
  const dir = git(cwd, ['rev-parse', '--show-toplevel']).trim();
  const steps = new Map();
  const records = readRecords(recordsDir(dir));
  for (const { files } of records) for (const file of files) steps.set(file.path, [...(steps.get(file.path) ?? []), file]);
  const { all, from, open } = uncovered(dir, base, 'HEAD', steps);
  const result = { changed: all.length, lost: [], reviewBase: from, state: 'complete', uncommitted: [], unreviewed: open };
  if (all.length === 0) return { ...result, state: 'empty' };
  const plugin = git(dir, ['ls-files', '--', '.claude-plugin', '*/.claude-plugin/*']).trim() !== '';
  if (open.length > 0 && all.every((path) => isProse(path, plugin))) return { ...result, state: 'no-code' };
  Object.assign(result, missing(dir, records, from, new Set(all)));
  result.lost = result.lost.filter((path) => !isProse(path, plugin));
  if (open.length === 0 && result.lost.length === 0) return result;
  result.state = open.length === all.length ? 'none' : 'partial';
  if (result.lost.length > 0) return result; // what is missing shows only in the whole range
  for (const commit of git(dir, ['rev-list', `--max-count=${MAX_COMMITS}`, `${from}..HEAD`]).split('\n').filter(Boolean).slice(1)) {
    const at = uncovered(dir, base, commit, steps, true);
    if (at.from !== from) break; // the base was merged in after it: only the whole range shows what that merge undid
    if (at.all.length > 0 && at.open.length === 0) return { ...result, reviewBase: commit, state: 'partial' };
  }
  return result;
}

export function parseArgs(argv) {
  const [command, ...rest] = argv;
  const args = { base: null, command, dir: process.cwd(), exclude: [], json: false };
  if (!command || command === '--help' || command === '-h') return { ...args, command: 'help' };
  if (command !== 'write' && command !== 'check') throw new Error(`unknown command ${command}`);
  for (let i = 0; i < rest.length; i++) {
    const [name, inline] = rest[i].split(/=(.*)/s);
    const value = () => {
      const given = inline ?? rest[++i];
      if (!given) throw new Error(`${name} needs a value`);
      return given;
    };
    if (name === '--base') args.base = value();
    else if (name === '--dir') args.dir = value();
    else if (name === '--exclude' && command === 'write') args.exclude.push(value());
    else if (name === '--json' && command === 'check') args.json = true;
    else throw new Error(`unknown option ${rest[i]}`);
  }
  if (!args.base) throw new Error('--base is missing');
  return args;
}

/** A file name is foreign text: no control characters into the terminal */
const printable = (path) => path.replace(/\p{C}/gu, '?');

export function main(argv) {
  let args;
  try {
    args = parseArgs(argv);
  } catch (error) {
    console.error(`${error.message}\n\n${HELP}`);
    return 3;
  }
  if (args.command === 'help') {
    console.log(HELP);
    return 0;
  }
  try {
    if (args.command === 'write') {
      const { base, files } = write(args.dir, args);
      console.log(`recorded: ${files.length} files reviewed against ${base.slice(0, 12)}`);
      return 0;
    }
    const result = check(args.dir, args);
    if (args.json) console.log(JSON.stringify(result, null, 2));
    else {
      console.log(`review: ${result.state} (${result.changed - result.unreviewed.length} of ${result.changed} changed files covered)`);
      if (result.state === 'partial' || result.state === 'none') {
        console.log(`review-base: ${result.reviewBase}`);
        for (const path of result.unreviewed) console.log(`  not reviewed  ${printable(path)}`);
        for (const path of result.lost) console.log(`  reviewed, but no longer in the branch  ${printable(path)}`);
      }
      for (const path of result.uncommitted) console.log(`note: reviewed, but not committed  ${printable(path)}`);
    }
    return result.state === 'partial' || result.state === 'none' ? 1 : 0;
  } catch (error) {
    console.error(`not answerable: ${(error.stderr || error.message || String(error)).toString().trim()}`);
    return 3;
  }
}

const invokedDirectly = process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url);
if (invokedDirectly) process.exit(main(process.argv.slice(2)));
