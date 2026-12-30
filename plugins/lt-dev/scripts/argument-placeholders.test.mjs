// Claude Code replaces a dollar sign followed by a digit in a command or SKILL.md body with the argument at that
// position. A shell or JavaScript snippet that uses one (awk fields, regex groups) then runs with the argument text.
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const pluginsRoot = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
// The repository's own commands and skills follow the same rule; an installed plugin does not carry them.
const projectRoot = join(pluginsRoot, '..', '.claude');
const PLACEHOLDER = /\$[0-9]/;

function bodies() {
  return [...bodiesIn(pluginsRoot, '[^/]+/'), ...(existsSync(projectRoot) ? bodiesIn(projectRoot, '') : [])];
}

function bodiesIn(root, prefix) {
  const command = new RegExp(`^${prefix}commands/`);
  const skill = new RegExp(`^${prefix}skills/[^/]+/SKILL\\.md$`);
  return readdirSync(root, { recursive: true, withFileTypes: true })
    .filter((entry) => entry.isFile() && entry.name.endsWith('.md'))
    .map((entry) => join(entry.parentPath, entry.name))
    .filter((file) => {
      const path = relative(root, file).replaceAll('\\', '/');
      return command.test(path) || skill.test(path);
    });
}

test('command and skill bodies are found', () => {
  assert.ok(bodies().length > 80);
});

test('no command or skill body uses a dollar sign followed by a digit', () => {
  const hits = bodies().flatMap((file) =>
    readFileSync(file, 'utf8')
      .split('\n')
      .map((line, index) => ({ line, number: index + 1 }))
      .filter(({ line }) => PLACEHOLDER.test(line))
      .map(({ line, number }) => `${relative(pluginsRoot, file)}:${number} ${line.trim().slice(0, 100)}`),
  );
  assert.deepEqual(hits, [], 'write awk fields as $(1) and regex groups by name');
});
