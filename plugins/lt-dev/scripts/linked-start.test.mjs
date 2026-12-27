// Every script here also works as a module, so it compares its own address with the started file. Node gives the real
// path of the module, but the path as typed in argv[1]: behind a linked directory (a symlinked ~/.claude) the two differ,
// and a script that does not resolve the link does nothing and exits 0, which reads as a passed check (2026-12-28).
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const PLUGINS = fileURLToPath(new URL('../../', import.meta.url));

test('every script resolves links before it decides whether it was started directly', () => {
  const scripts = readdirSync(PLUGINS, { recursive: true }).filter((file) => /\.mjs$/.test(file) && !/\.test\.mjs$|node_modules/.test(file));
  const comparisons = scripts.flatMap((file) =>
    readFileSync(join(PLUGINS, file), 'utf8')
      .split('\n')
      .filter((line) => line.includes('process.argv[1]') && line.includes('import.meta.url'))
      .map((line) => ({ file, line })),
  );
  assert.ok(comparisons.length >= 14, `only ${comparisons.length} comparisons found`);
  assert.deepEqual(comparisons.filter(({ line }) => !line.includes('realpathSync(process.argv[1])')), []);
});

test('a gate started through a linked directory still fails on a usage error', () => {
  const dir = mkdtempSync(join(tmpdir(), 'linked-start-'));
  try {
    symlinkSync(PLUGINS, join(dir, 'plugins'), 'junction');
    for (const script of ['adr', 'check-page-speed', 'check-runtime-images', 'context-budget']) {
      const { status } = spawnSync(process.execPath, [join(dir, 'plugins', 'lt-dev', 'scripts', `${script}.mjs`), '--no-such-option']);
      assert.ok(status > 0, `${script} exited ${status}`);
    }
  } finally {
    rmSync(dir, { force: true, recursive: true });
  }
});
