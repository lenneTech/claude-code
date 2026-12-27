#!/usr/bin/env node
// ng-base-paths.mjs — the tsconfig `paths` a vendored @lenne.tech/ng-base needs, derived from the core itself.
//
// In vendor mode the library source sits in <app>/src/core/ and the app's tsconfig.json maps every
// package specifier onto it, one key per entry point: `@lenne.tech/ng-base` → the root entry file,
// `@lenne.tech/ng-base/<entry>` → that entry's file. The core declares its entry points in one of two
// layouts:
//
// - From ng-base 22.2.0: `src/core/ng-base.exports.json`, `{ "package", "version", "exports" }`, the
//   library's `package.json#exports` copied verbatim (`".": "./src/public-api.ts"`,
//   `"./auth": "./auth/src/public-api.ts"`, …). It wins when it declares at least one TypeScript entry
//   point, so a core a sync left with stale `ng-package.json` files maps the new entries.
// - 22.0.x and 22.1.x: one `ng-package.json` per entry point, whose `lib.entryFile` names the file
//   (ng-packagr's default `src/public_api.ts` when it names none).
//
// An upstream sync can add, nest or remove entry points (`@lenne.tech/ng-base/ui/provide`,
// `@lenne.tech/ng-base/files/ui`), so the mapping is re-derived after every sync instead of being
// edited by hand. Same rules as the lt CLI's ngBaseTsconfigPaths (cli src/lib/ng-base-vendor.ts,
// from 1.61.3): symlinks are never followed, node_modules and dist are skipped, an exports key or
// target that is absolute or climbs out (`..`) is ignored, a pattern key (`*`) and a target that is no
// `.ts` source (`.d.ts`, stylesheets) are skipped, and an entry whose file is missing or resolves
// outside src/core is left out, because a mapping onto nothing turns every import of it into a
// confusing TS2307.
//
// Usage:
//   node ng-base-paths.mjs [<app dir>]           print the derived mapping as JSON
//   node ng-base-paths.mjs [<app dir>] --check   compare it with <app>/tsconfig.json
//   node ng-base-paths.mjs [<app dir>] --write-exports <projects/ng-base/package.json>
//       a sync to 22.2.0 or newer: write src/core/ng-base.exports.json from the target library's
//       manifest (as the lt CLI writes it) and remove the ng-package.json files left in src/core
// Exit codes: 0 mapping printed / tsconfig agrees / record written, 1 tsconfig differs (missing, stale
// or wrong keys listed on stderr), 2 usage error or no vendored core, 3 tsconfig.json not readable,
// 4 the manifest is not @lenne.tech/ng-base or declares no entry point whose file is in src/core.

import { lstatSync, readdirSync, readFileSync, realpathSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { join, posix, sep } from 'node:path';
import { pathToFileURL } from 'node:url';

export const NG_BASE_PACKAGE = '@lenne.tech/ng-base';
/** The core's record of the library's `package.json#exports` (ng-base 22.2.0 on); a contract with the lt CLI. */
export const NG_BASE_EXPORTS_FILE = 'ng-base.exports.json';
const DEFAULT_ENTRY_FILE = 'src/public_api.ts';
const SKIP_DIRS = new Set(['node_modules', 'dist', '.claude']);

function entryFileOf(ngPackageJson) {
  let config;
  try {
    config = JSON.parse(readFileSync(ngPackageJson, 'utf8'));
  } catch {
    return undefined;
  }
  const entryFile = config?.lib?.entryFile ?? DEFAULT_ENTRY_FILE;
  if (typeof entryFile !== 'string' || !entryFile) return undefined;
  const normalized = posix.normalize(entryFile.replaceAll('\\', '/')).replace(/^\.\//, '');
  if (normalized.startsWith('/') || /^[A-Za-z]:/.test(normalized) || normalized.split('/').includes('..')) {
    return undefined;
  }
  return normalized;
}

/** A relative path inside the core with `./` and backslashes normalised; undefined when absolute or climbing out. */
function treePath(file) {
  if (typeof file !== 'string') return undefined;
  const normalized = file.replaceAll('\\', '/').replace(/^\.\//, '');
  if (!normalized || normalized.startsWith('/') || /^[A-Za-z]:/.test(normalized) || normalized.split('/').includes('..')) {
    return undefined;
  }
  return normalized;
}

const isTypeScriptSource = (file) => file.endsWith('.ts') && !file.endsWith('.d.ts');

/** The file an exports value points at: a string, or the first TypeScript source among `default`, `import`, `types`. */
function exportTarget(value) {
  if (typeof value === 'string') return value;
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    for (const condition of ['default', 'import', 'types']) {
      const target = exportTarget(value[condition]);
      if (target && isTypeScriptSource(target)) return target;
    }
  }
  return undefined;
}

/** `ng-base.exports.json` of the core, when it is a regular file naming this package; otherwise undefined. */
export function readExportsRecord(core) {
  const file = join(core, NG_BASE_EXPORTS_FILE);
  try {
    if (!lstatSync(file).isFile()) return undefined;
    const record = parseJsonc(readFileSync(file, 'utf8'));
    if (!record || typeof record !== 'object' || Array.isArray(record)) return undefined;
    return (record.package ?? NG_BASE_PACKAGE) === NG_BASE_PACKAGE ? record : undefined;
  } catch {
    return undefined;
  }
}

/**
 * The mapping an exports map declares: keys `.` and `./<entry>` without `*`, each onto a `.ts` source
 * (not `.d.ts`) whose real path is a file inside the core.
 */
export function pathsFromExports(core, exportsMap, prefix = './src/core') {
  const paths = {};
  if (!exportsMap || typeof exportsMap !== 'object' || Array.isArray(exportsMap)) return paths;
  let root;
  try {
    root = realpathSync(core);
  } catch {
    return paths;
  }
  for (const [key, value] of Object.entries(exportsMap)) {
    const entry = key === '.' ? '' : key.startsWith('./') ? treePath(key.slice(2)) : undefined;
    if (entry === undefined || entry.includes('*') || entry.endsWith('/')) continue;
    const file = treePath(exportTarget(value));
    if (!file || !isTypeScriptSource(file)) continue;
    try {
      const real = realpathSync(join(core, ...file.split('/')));
      if (!real.startsWith(root + sep) || !statSync(real).isFile()) continue;
    } catch {
      continue;
    }
    paths[entry ? `${NG_BASE_PACKAGE}/${entry}` : NG_BASE_PACKAGE] = [`${prefix}/${file}`];
  }
  return paths;
}

const sortKeys = (paths) => Object.fromEntries(Object.entries(paths).sort(([a], [b]) => a.localeCompare(b)));

/**
 * The mapping for the core at `<appDir>/src/core`, keyed by package specifier, sorted: from
 * `ng-base.exports.json` when it declares at least one entry point, otherwise from the `ng-package.json` files.
 */
export function deriveNgBasePaths(appDir, prefix = './src/core') {
  const core = join(appDir, 'src', 'core');
  const fromExports = pathsFromExports(core, readExportsRecord(core)?.exports, prefix);
  if (Object.keys(fromExports).length) return sortKeys(fromExports);
  return pathsFromNgPackages(core, prefix);
}

/** The ng-packagr layout (ng-base 22.0.x and 22.1.x): one key per `ng-package.json`. */
function pathsFromNgPackages(core, prefix) {
  const paths = {};
  const walk = (dir, rel) => {
    let entries;
    try {
      entries = readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      if (entry.isSymbolicLink()) continue;
      if (entry.isDirectory()) {
        if (!SKIP_DIRS.has(entry.name)) walk(join(dir, entry.name), [...rel, entry.name]);
        continue;
      }
      if (!entry.isFile() || entry.name !== 'ng-package.json') continue;
      const entryFile = entryFileOf(join(dir, entry.name));
      if (!entryFile) continue;
      const target = join(dir, ...entryFile.split('/'));
      try {
        if (!lstatSync(target).isFile()) continue;
      } catch {
        continue;
      }
      const key = rel.length ? `${NG_BASE_PACKAGE}/${rel.join('/')}` : NG_BASE_PACKAGE;
      paths[key] = [posix.join(prefix, ...rel, entryFile).replace(/^(?!\.)/, './')];
    }
  };
  walk(core, []);
  return sortKeys(paths);
}

/** Every `ng-package.json` below the core, relative to it; symlinks, node_modules and dist are not entered. */
export function ngPackageFiles(core) {
  const found = [];
  const walk = (dir, rel) => {
    let entries;
    try {
      entries = readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      if (entry.isSymbolicLink()) continue;
      if (entry.isDirectory()) {
        if (!SKIP_DIRS.has(entry.name)) walk(join(dir, entry.name), [...rel, entry.name]);
      } else if (entry.isFile() && entry.name === 'ng-package.json') {
        found.push([...rel, entry.name].join('/'));
      }
    }
  };
  walk(core, []);
  return found.sort();
}

/**
 * After a sync to ng-base 22.2.0 or newer: records the target library's `package.json#exports` in
 * `src/core/ng-base.exports.json` (`{ exports, package, version }`, two-space JSON, as the lt CLI writes it)
 * and removes the `ng-package.json` files the older layout left in the core. Refuses a manifest that is not
 * this package or whose exports map no file present in the core, and a core that is a symlink.
 */
export function writeExportsRecord(appDir, manifestFile) {
  const core = join(appDir, 'src', 'core');
  try {
    if (!lstatSync(core).isDirectory()) return { code: 2, error: `no vendored core directory at ${core}` };
  } catch {
    return { code: 2, error: `no vendored core at ${core}` };
  }
  let manifest;
  try {
    manifest = JSON.parse(readFileSync(manifestFile, 'utf8'));
  } catch (error) {
    return { code: 4, error: `cannot read ${manifestFile}: ${error.message}` };
  }
  if (manifest?.name !== NG_BASE_PACKAGE) return { code: 4, error: `${manifestFile} is not the ${NG_BASE_PACKAGE} manifest` };
  const paths = pathsFromExports(core, manifest.exports);
  if (!Object.keys(paths).length) {
    return { code: 4, error: `the exports of ${manifestFile} map no entry point whose file is in src/core (apply the sync first)` };
  }
  const record = { exports: manifest.exports, package: NG_BASE_PACKAGE, version: manifest.version };
  writeFileSync(join(core, NG_BASE_EXPORTS_FILE), `${JSON.stringify(record, null, 2)}\n`);
  const removed = ngPackageFiles(core);
  for (const file of removed) rmSync(join(core, ...file.split('/')));
  return { code: 0, entries: Object.keys(paths).length, removed };
}

/** JSON with comments and trailing commas, as `ng new` writes tsconfig.json. Strings are left intact. */
export function parseJsonc(text) {
  let out = '';
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (c === '"') {
      let j = i + 1;
      while (j < text.length && text[j] !== '"') j += text[j] === '\\' ? 2 : 1;
      out += text.slice(i, j + 1);
      i = j;
    } else if (c === '/' && text[i + 1] === '/') {
      while (i < text.length && text[i] !== '\n') i++;
      out += '\n';
    } else if (c === '/' && text[i + 1] === '*') {
      i += 2;
      while (i < text.length && !(text[i] === '*' && text[i + 1] === '/')) i++;
      i++;
    } else {
      out += c;
    }
  }
  return JSON.parse(out.replace(/,(\s*[}\]])/g, '$1'));
}

/** Differences between the derived mapping and the ng-base keys of a tsconfig's compilerOptions.paths. */
export function comparePaths(derived, tsconfigPaths = {}) {
  const current = Object.fromEntries(
    Object.entries(tsconfigPaths).filter(([key]) => key === NG_BASE_PACKAGE || key.startsWith(`${NG_BASE_PACKAGE}/`)),
  );
  const problems = [];
  for (const [key, value] of Object.entries(derived)) {
    if (!current[key]) problems.push(`missing: ${key} -> ${value[0]}`);
    else if (JSON.stringify(current[key]) !== JSON.stringify(value)) {
      problems.push(`wrong: ${key} is ${JSON.stringify(current[key])}, expected ${JSON.stringify(value)}`);
    }
  }
  for (const key of Object.keys(current)) {
    if (!derived[key]) problems.push(`stale: ${key} has no entry point in src/core any more`);
  }
  return problems;
}

if (process.argv[1] && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href) {
  const args = process.argv.slice(2);
  const check = args.includes('--check');
  const writeAt = args.indexOf('--write-exports');
  const manifestFile = writeAt >= 0 ? args[writeAt + 1] : undefined;
  if (writeAt >= 0 && (!manifestFile || manifestFile.startsWith('--'))) {
    process.stderr.write('ng-base-paths: --write-exports needs the path of the target projects/ng-base/package.json\n');
    process.exit(2);
  }
  const appDir = args.find((a, i) => !a.startsWith('--') && (writeAt < 0 || i !== writeAt + 1)) ?? process.cwd();
  if (manifestFile) {
    const result = writeExportsRecord(appDir, manifestFile);
    if (result.code) {
      process.stderr.write(`ng-base-paths: ${result.error}\n`);
      process.exit(result.code);
    }
    process.stdout.write(
      `wrote src/core/${NG_BASE_EXPORTS_FILE} (${result.entries} entry points)` +
        (result.removed.length ? `; removed ${result.removed.map((f) => `src/core/${f}`).join(', ')}` : '') +
        '\n',
    );
    process.exit(0);
  }
  const derived = deriveNgBasePaths(appDir);
  if (!Object.keys(derived).length) {
    process.stderr.write(`ng-base-paths: no vendored ng-base entry point under ${join(appDir, 'src', 'core')}\n`);
    process.exit(2);
  }
  if (!check) {
    process.stdout.write(`${JSON.stringify(derived, null, 2)}\n`);
    process.exit(0);
  }
  let tsconfig;
  try {
    tsconfig = parseJsonc(readFileSync(join(appDir, 'tsconfig.json'), 'utf8'));
  } catch (error) {
    process.stderr.write(`ng-base-paths: cannot read tsconfig.json: ${error.message}\n`);
    process.exit(3);
  }
  const problems = comparePaths(derived, tsconfig?.compilerOptions?.paths);
  if (problems.length) {
    process.stderr.write(`${problems.join('\n')}\n`);
    process.exit(1);
  }
  process.stdout.write(`tsconfig.json maps all ${Object.keys(derived).length} ng-base entry points\n`);
}
