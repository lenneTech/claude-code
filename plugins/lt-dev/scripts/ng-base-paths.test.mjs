// Tests for ng-base-paths.mjs. Run: node --test plugins/lt-dev/scripts/ng-base-paths.test.mjs
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { comparePaths, deriveNgBasePaths, NG_BASE_EXPORTS_FILE, ngPackageFiles, parseJsonc } from './ng-base-paths.mjs';

const SCRIPT = join(dirname(fileURLToPath(import.meta.url)), 'ng-base-paths.mjs');

function entry(core, rel, entryFile = 'src/public-api.ts', { config } = {}) {
  const dir = join(core, ...rel);
  mkdirSync(join(dir, dirname(entryFile)), { recursive: true });
  writeFileSync(join(dir, 'ng-package.json'), JSON.stringify(config ?? { lib: { entryFile } }));
  writeFileSync(join(dir, entryFile), 'export {};\n');
}

function app() {
  const root = mkdtempSync(join(tmpdir(), 'ng-base-paths-'));
  const core = join(root, 'src', 'core');
  entry(core, []);
  entry(core, ['auth']);
  entry(core, ['ui']);
  entry(core, ['ui', 'provide']);
  entry(core, ['files', 'ui']);
  return { root, core };
}

test('maps the root, every entry point and nested entries, sorted', (t) => {
  const { root } = app();
  t.after(() => rmSync(root, { recursive: true, force: true }));
  assert.deepEqual(deriveNgBasePaths(root), {
    '@lenne.tech/ng-base': ['./src/core/src/public-api.ts'],
    '@lenne.tech/ng-base/auth': ['./src/core/auth/src/public-api.ts'],
    '@lenne.tech/ng-base/files/ui': ['./src/core/files/ui/src/public-api.ts'],
    '@lenne.tech/ng-base/ui': ['./src/core/ui/src/public-api.ts'],
    '@lenne.tech/ng-base/ui/provide': ['./src/core/ui/provide/src/public-api.ts'],
  });
});

test('leaves out entries that point at nothing or outside their directory, and never follows a symlink', (t) => {
  const { root, core } = app();
  t.after(() => rmSync(root, { recursive: true, force: true }));
  mkdirSync(join(core, 'ghost'));
  writeFileSync(join(core, 'ghost', 'ng-package.json'), JSON.stringify({ lib: { entryFile: 'src/missing.ts' } }));
  mkdirSync(join(core, 'escape'));
  writeFileSync(join(core, 'escape', 'ng-package.json'), JSON.stringify({ lib: { entryFile: '../auth/src/public-api.ts' } }));
  const outside = mkdtempSync(join(tmpdir(), 'ng-base-outside-'));
  t.after(() => rmSync(outside, { recursive: true, force: true }));
  entry(outside, ['planted']);
  symlinkSync(join(outside, 'planted'), join(core, 'planted'));
  mkdirSync(join(core, 'node_modules', 'x'), { recursive: true });
  entry(join(core, 'node_modules'), ['x']);
  const keys = Object.keys(deriveNgBasePaths(root));
  assert.ok(!keys.some((k) => /ghost|escape|planted|node_modules|\/x$/.test(k)), keys.join(', '));
});

test('uses ng-packagr\'s default entry file when ng-package.json names none', (t) => {
  const { root, core } = app();
  t.after(() => rmSync(root, { recursive: true, force: true }));
  entry(core, ['legacy'], 'src/public_api.ts', { config: { lib: {} } });
  assert.deepEqual(deriveNgBasePaths(root)['@lenne.tech/ng-base/legacy'], ['./src/core/legacy/src/public_api.ts']);
});

// ng-base 22.2.0 on: no ng-package.json, the core carries the library's package.json#exports.
function exportsApp(exportsMap, { files = [], record } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'ng-base-exports-'));
  const core = join(root, 'src', 'core');
  for (const file of files) {
    mkdirSync(join(core, dirname(file)), { recursive: true });
    writeFileSync(join(core, file), 'export {};\n');
  }
  mkdirSync(core, { recursive: true });
  writeFileSync(
    join(core, NG_BASE_EXPORTS_FILE),
    JSON.stringify(record ?? { exports: exportsMap, package: '@lenne.tech/ng-base', version: '22.2.0' }),
  );
  return { root, core };
}

const EXPORTS_22_2 = {
  '.': './src/public-api.ts',
  './auth': './auth/src/public-api.ts',
  './files/ui': './files/ui/src/public-api.ts',
  './ui': { default: './ui/src/public-api.ts', types: './ui/src/public-api.d.ts' },
  './ui/provide': './ui/provide/src/public-api.ts',
  './ui/styles/*': { default: './ui/styles/*', style: './ui/styles/*' },
  './i18n/*': { default: './i18n/*' },
};
const FILES_22_2 = [
  'src/public-api.ts',
  'auth/src/public-api.ts',
  'files/ui/src/public-api.ts',
  'ui/src/public-api.ts',
  'ui/provide/src/public-api.ts',
];

test('22.2.0 on: maps the exports of ng-base.exports.json and skips pattern and stylesheet keys', (t) => {
  const { root } = exportsApp(EXPORTS_22_2, { files: FILES_22_2 });
  t.after(() => rmSync(root, { recursive: true, force: true }));
  assert.deepEqual(deriveNgBasePaths(root), {
    '@lenne.tech/ng-base': ['./src/core/src/public-api.ts'],
    '@lenne.tech/ng-base/auth': ['./src/core/auth/src/public-api.ts'],
    '@lenne.tech/ng-base/files/ui': ['./src/core/files/ui/src/public-api.ts'],
    '@lenne.tech/ng-base/ui': ['./src/core/ui/src/public-api.ts'],
    '@lenne.tech/ng-base/ui/provide': ['./src/core/ui/provide/src/public-api.ts'],
  });
});

test('22.2.0 on: ng-base.exports.json wins over ng-package.json files a sync left behind', (t) => {
  const { root, core } = exportsApp(
    { '.': './src/public-api.ts', './bug': './bug/src/public-api.ts' },
    { files: ['src/public-api.ts', 'bug/src/public-api.ts'] },
  );
  t.after(() => rmSync(root, { recursive: true, force: true }));
  entry(core, ['legacy-only']);
  assert.deepEqual(Object.keys(deriveNgBasePaths(root)), ['@lenne.tech/ng-base', '@lenne.tech/ng-base/bug']);
});

test('22.2.0 on: keys and targets that climb out, are absolute, are no .ts source or resolve outside src/core are left out', (t) => {
  const outside = mkdtempSync(join(tmpdir(), 'ng-base-outside-'));
  t.after(() => rmSync(outside, { recursive: true, force: true }));
  writeFileSync(join(outside, 'planted.ts'), 'export {};\n');
  const { root, core } = exportsApp(
    {
      '.': './src/public-api.ts',
      './climb': '../escape/public-api.ts',
      './../up': './src/public-api.ts',
      './abs': join(outside, 'planted.ts'),
      './types': './types/index.d.ts',
      './js': './js/index.js',
      './linked': './linked/public-api.ts',
      './missing': './missing/src/public-api.ts',
      noDotSlash: './src/public-api.ts',
    },
    { files: ['src/public-api.ts', 'types/index.d.ts', 'js/index.js'] },
  );
  t.after(() => rmSync(root, { recursive: true, force: true }));
  mkdirSync(join(core, 'linked'));
  symlinkSync(join(outside, 'planted.ts'), join(core, 'linked', 'public-api.ts'));
  assert.deepEqual(Object.keys(deriveNgBasePaths(root)), ['@lenne.tech/ng-base']);
});

test('22.2.0 on: an exports record of another package, a symlinked record or one without .ts entries falls back to ng-package.json', (t) => {
  const foreign = exportsApp(null, {
    files: ['src/public-api.ts'],
    record: { exports: { '.': './src/public-api.ts' }, package: '@other/lib', version: '1.0.0' },
  });
  t.after(() => rmSync(foreign.root, { recursive: true, force: true }));
  entry(foreign.core, ['auth']);
  assert.deepEqual(Object.keys(deriveNgBasePaths(foreign.root)), ['@lenne.tech/ng-base/auth']);

  const stylesOnly = exportsApp({ './ui/styles/*': './ui/styles/*' });
  t.after(() => rmSync(stylesOnly.root, { recursive: true, force: true }));
  entry(stylesOnly.core, ['ui']);
  assert.deepEqual(Object.keys(deriveNgBasePaths(stylesOnly.root)), ['@lenne.tech/ng-base/ui']);

  const { root, core } = app();
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const elsewhere = mkdtempSync(join(tmpdir(), 'ng-base-record-'));
  t.after(() => rmSync(elsewhere, { recursive: true, force: true }));
  writeFileSync(join(elsewhere, 'record.json'), JSON.stringify({ exports: { './planted': './auth/src/public-api.ts' } }));
  symlinkSync(join(elsewhere, 'record.json'), join(core, NG_BASE_EXPORTS_FILE));
  assert.ok(!('@lenne.tech/ng-base/planted' in deriveNgBasePaths(root)));
});

test('22.2.0 on: the CLI checks a tsconfig against ng-base.exports.json', (t) => {
  const { root } = exportsApp(EXPORTS_22_2, { files: FILES_22_2 });
  t.after(() => rmSync(root, { recursive: true, force: true }));
  writeFileSync(join(root, 'tsconfig.json'), JSON.stringify({ compilerOptions: { paths: { '@lenne.tech/ng-base': ['./src/core/src/public-api.ts'] } } }));
  const stale = spawnSync(process.execPath, [SCRIPT, root, '--check'], { encoding: 'utf8' });
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /missing: @lenne\.tech\/ng-base\/files\/ui/);
  const paths = JSON.parse(spawnSync(process.execPath, [SCRIPT, root], { encoding: 'utf8' }).stdout);
  writeFileSync(join(root, 'tsconfig.json'), JSON.stringify({ compilerOptions: { paths } }));
  assert.equal(spawnSync(process.execPath, [SCRIPT, root, '--check'], { encoding: 'utf8' }).status, 0);
});

test('--write-exports: a sync to 22.2.0 writes the record as the lt CLI does and removes the old ng-package.json files', (t) => {
  const { root, core } = app();
  t.after(() => rmSync(root, { recursive: true, force: true }));
  // The synced tree: the 22.2.0 files are in place, the ng-package.json files of 22.1.x are still there.
  for (const file of FILES_22_2) {
    mkdirSync(join(core, dirname(file)), { recursive: true });
    writeFileSync(join(core, file), 'export {};\n');
  }
  const manifest = join(root, 'package.json');
  writeFileSync(manifest, JSON.stringify({ exports: EXPORTS_22_2, name: '@lenne.tech/ng-base', version: '22.2.0' }));
  const written = spawnSync(process.execPath, [SCRIPT, root, '--write-exports', manifest], { encoding: 'utf8' });
  assert.equal(written.status, 0, written.stderr);
  assert.match(written.stdout, /wrote src\/core\/ng-base\.exports\.json \(5 entry points\); removed src\/core\/auth\/ng-package\.json/);
  assert.equal(
    readFileSync(join(core, NG_BASE_EXPORTS_FILE), 'utf8'),
    `${JSON.stringify({ exports: EXPORTS_22_2, package: '@lenne.tech/ng-base', version: '22.2.0' }, null, 2)}\n`,
  );
  assert.deepEqual(ngPackageFiles(core), []);
  assert.ok(existsSync(join(core, 'ui', 'provide', 'src', 'public-api.ts')), 'only ng-package.json files are removed');
  assert.deepEqual(Object.keys(deriveNgBasePaths(root)), [
    '@lenne.tech/ng-base',
    '@lenne.tech/ng-base/auth',
    '@lenne.tech/ng-base/files/ui',
    '@lenne.tech/ng-base/ui',
    '@lenne.tech/ng-base/ui/provide',
  ]);
});

test('--write-exports refuses another manifest, exports that map nothing in the core, a symlinked core and a missing path', (t) => {
  const { root, core } = app();
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const run = (args) => spawnSync(process.execPath, [SCRIPT, ...args], { encoding: 'utf8' });
  const other = join(root, 'other.json');
  writeFileSync(other, JSON.stringify({ exports: EXPORTS_22_2, name: '@other/lib' }));
  assert.equal(run([root, '--write-exports', other]).status, 4);
  const ahead = join(root, 'ahead.json');
  writeFileSync(ahead, JSON.stringify({ exports: { './new': './new/src/public-api.ts' }, name: '@lenne.tech/ng-base' }));
  const notSynced = run([root, '--write-exports', ahead]);
  assert.equal(notSynced.status, 4);
  assert.match(notSynced.stderr, /apply the sync first/);
  assert.ok(!existsSync(join(core, NG_BASE_EXPORTS_FILE)), 'nothing written on refusal');
  assert.equal(ngPackageFiles(core).length, 5, 'nothing removed on refusal');
  const linked = mkdtempSync(join(tmpdir(), 'ng-base-linked-'));
  t.after(() => rmSync(linked, { recursive: true, force: true }));
  mkdirSync(join(linked, 'src'));
  symlinkSync(core, join(linked, 'src', 'core'));
  assert.equal(run([linked, '--write-exports', ahead]).status, 2);
  assert.equal(run([root, '--write-exports']).status, 2);
});

test('reads a tsconfig with comments and trailing commas, and keeps // inside strings', () => {
  const parsed = parseJsonc('/* header */\n{\n  // a comment\n  "compilerOptions": { "baseUrl": "http://x//y", "paths": {}, },\n}\n');
  assert.equal(parsed.compilerOptions.baseUrl, 'http://x//y');
});

test('reports missing, wrong and stale ng-base keys, and ignores other paths', () => {
  const derived = {
    '@lenne.tech/ng-base': ['./src/core/src/public-api.ts'],
    '@lenne.tech/ng-base/auth': ['./src/core/auth/src/public-api.ts'],
  };
  const problems = comparePaths(derived, {
    '@lenne.tech/ng-base': ['./src/core/src/public-api.ts'],
    '@lenne.tech/ng-base/auth': ['./src/core/auth/public-api.ts'],
    '@lenne.tech/ng-base/sync': ['./src/core/sync/src/public-api.ts'],
    '@app/*': ['./src/app/*'],
  });
  assert.equal(problems.length, 2);
  assert.match(problems.join('\n'), /wrong: @lenne\.tech\/ng-base\/auth/);
  assert.match(problems.join('\n'), /stale: @lenne\.tech\/ng-base\/sync/);
  assert.match(comparePaths(derived, {}).join('\n'), /missing: @lenne\.tech\/ng-base\/auth/);
});

test('the CLI exits 1 on a stale tsconfig, 0 once it agrees, and 2 without a vendored core', (t) => {
  const { root } = app();
  t.after(() => rmSync(root, { recursive: true, force: true }));
  writeFileSync(join(root, 'tsconfig.json'), '// generated\n{ "compilerOptions": { "paths": { "@lenne.tech/ng-base": ["./src/core/src/public-api.ts"] } } }\n');
  const stale = spawnSync(process.execPath, [SCRIPT, root, '--check'], { encoding: 'utf8' });
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /missing: @lenne\.tech\/ng-base\/ui\/provide/);
  const printed = spawnSync(process.execPath, [SCRIPT, root], { encoding: 'utf8' });
  assert.equal(printed.status, 0);
  const paths = JSON.parse(printed.stdout);
  writeFileSync(join(root, 'tsconfig.json'), JSON.stringify({ compilerOptions: { paths } }));
  assert.equal(spawnSync(process.execPath, [SCRIPT, root, '--check'], { encoding: 'utf8' }).status, 0);
  const empty = mkdtempSync(join(tmpdir(), 'ng-base-empty-'));
  t.after(() => rmSync(empty, { recursive: true, force: true }));
  assert.equal(spawnSync(process.execPath, [SCRIPT, empty], { encoding: 'utf8' }).status, 2);
});
