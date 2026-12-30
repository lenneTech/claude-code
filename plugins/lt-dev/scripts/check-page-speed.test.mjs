// Offline tests for check-page-speed.mjs: a local HTTP server plays the app, Lighthouse is stubbed.
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import http from 'node:http';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { brotliCompressSync, gzipSync } from 'node:zlib';

import {
  assetUrls,
  checkDelivery,
  compare,
  exitCodeOf,
  formatReport,
  imageNotices,
  isDevServer,
  isLocal,
  isPrivateArea,
  measure,
  npxCall,
  medianRun,
  parseArgs,
  readLighthouse,
  tags,
} from './check-page-speed.mjs';

const SCRIPT = fileURLToPath(new URL('./check-page-speed.mjs', import.meta.url));
const FILLER = 'compressible text '.repeat(200);

/** Serve `routes` (path -> { body, type, encoding, status, headers }) while `use` runs */
async function withServer(routes, use) {
  const seen = [];
  const server = http.createServer((req, res) => {
    seen.push({ headers: req.headers, url: req.url });
    const route = routes[req.url];
    if (!route) return res.writeHead(404).end();
    const packed = { br: brotliCompressSync, gzip: gzipSync }[route.encoding];
    const headers = { 'content-type': route.type ?? 'text/html; charset=utf-8', ...route.headers };
    if (packed) Object.assign(headers, { 'content-encoding': route.encoding, vary: route.vary ?? 'Accept-Encoding' });
    res.writeHead(route.status ?? 200, headers);
    res.end(packed ? packed(route.body) : route.body);
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  try {
    return await use(`http://127.0.0.1:${server.address().port}`, seen);
  } finally {
    server.closeAllConnections();
    server.close();
  }
}

const PAGE = `<html><head><link rel="stylesheet" href="/a.css"><script type="module" src="/a.js"></script></head><body>${FILLER}</body></html>`;
const app = (encoding) => ({
  '/': { body: PAGE, encoding },
  '/a.css': { body: FILLER, encoding, type: 'text/css' },
  '/a.js': { body: FILLER, encoding, type: 'text/javascript' },
});

test('an uncompressed app: one finding each for HTML, CSS and JS', async () => {
  const page = await withServer(app(undefined), (url) => checkDelivery(`${url}/`));
  assert.deepEqual(page.errors, []);
  assert.deepEqual(page.findings.map((finding) => finding.split(' ')[0]).sort(), ['CSS', 'HTML', 'JS']);
  assert.equal(exitCodeOf([page]), 1);
});

for (const encoding of ['br', 'gzip']) {
  test(`a compressed app (${encoding}): no finding, asked without a cookie`, async () => {
    await withServer(app(encoding), async (url, seen) => {
      const page = await checkDelivery(`${url}/`);
      assert.deepEqual([page.errors, page.findings, page.notices, page.assets], [[], [], [], 2]);
      assert.equal(exitCodeOf([page]), 0);
      assert.ok(seen.every((request) => request.headers.cookie === undefined));
    });
  });
}

test('only the HTML compressed: JS and CSS are still findings', async () => {
  const routes = { ...app(undefined), '/': { body: PAGE, encoding: 'gzip' } };
  const page = await withServer(routes, (url) => checkDelivery(`${url}/`));
  assert.deepEqual(page.findings.map((finding) => finding.split(' ')[0]).sort(), ['CSS', 'JS']);
});

test('HTML of a login area: uncompressed is right, compressed is a notice, its JS and CSS still count', async () => {
  const plain = { ...app(undefined), '/auth/login': { body: PAGE } };
  const page = await withServer(plain, (url) => checkDelivery(`${url}/auth/login`));
  assert.deepEqual(page.findings.map((finding) => finding.split(' ')[0]).sort(), ['CSS', 'JS']);
  const packed = { ...app('br'), '/app': { body: PAGE, encoding: 'br' } };
  const compressed = await withServer(packed, (url) => checkDelivery(`${url}/app`));
  assert.deepEqual(compressed.findings, []);
  assert.match(compressed.notices[0], /BREACH/);
  assert.ok(isPrivateArea('https://a.test/auth?x=1') && !isPrivateArea('https://a.test/apples'));
  assert.ok(isPrivateArea('https://a.test/de/app') && isPrivateArea('https://a.test/en-GB/auth/login') && !isPrivateArea('https://a.test/shop/app'));
});

test('a page opened with a secret in the query is right to be uncompressed', async () => {
  const page = await withServer({ '/reset?token=abc': { body: FILLER } }, (url) => checkDelivery(`${url}/reset?token=abc`));
  assert.deepEqual([page.errors, page.findings], [[], []]);
  assert.ok(isPrivateArea('https://a.test/x?resetToken=1') && isPrivateArea('https://a.test/x?a=1&code=2'));
  assert.ok(!isPrivateArea('https://a.test/x?page=token') && !isPrivateArea('https://a.test/token'));
});

test('npx starts without a shell, an address with %…% or & stays one argument', () => {
  const hostile = 'https://a.test/?a=%CMDCMDLINE:~-1%&calc&rem';
  assert.deepEqual(npxCall([hostile], 'linux'), ['npx', [hostile]]);
  const node = join('some', 'node.exe');
  const cli = join('some', 'node_modules', 'npm', 'bin', 'npx-cli.js');
  assert.deepEqual(npxCall([hostile], 'win32', node, (path) => path === cli), [node, [cli, hostile]]);
  assert.throws(() => npxCall([hostile], 'win32', node, () => false), /npx-cli\.js/);
  // On the machine the test runs on, npx really starts this way
  const [command, args] = npxCall(['--version']);
  assert.match(spawnSync(command, args, { encoding: 'utf8' }).stdout, /^\d+\./);
});

test('several uncompressed files of a kind are one finding that names the largest', async () => {
  const html = `<script src="/a.js"></script><script src="/b.js"></script><script src="/c.js"></script>`;
  const js = (body, encoding) => ({ body, encoding, type: 'text/javascript' });
  const routes = { '/': { body: html }, '/a.js': js(FILLER), '/b.js': js(FILLER + FILLER), '/c.js': js(FILLER, 'br') };
  const page = await withServer(routes, (url) => checkDelivery(`${url}/`));
  assert.equal(page.findings.length, 1);
  assert.match(page.findings[0], /^JS is not compressed: 11 KB, .* in 2 of 3 files, the largest \(.*\/b\.js\)$/);
});

test('answers below 1 KB are not worth compressing', async () => {
  const page = await withServer({ '/': { body: '<html>short</html>' } }, (url) => checkDelivery(`${url}/`));
  assert.deepEqual([page.errors, page.findings], [[], []]);
});

test('compressed without Vary is a notice', async () => {
  const page = await withServer({ '/': { body: PAGE.replace(/<head>.*<\/head>/, ''), encoding: 'br', vary: 'Origin' } }, (url) =>
    checkDelivery(`${url}/`),
  );
  assert.deepEqual(page.findings, []);
  assert.match(page.notices[0], /Vary/);
});

test('a dev server, an error page, a missing asset, no HTML and no server are incomplete, never green', async () => {
  const cases = {
    'a dev server': { '/': { body: `<script src="/_nuxt/@vite/client"></script>${FILLER}` } },
    'a missing asset': { '/': { body: PAGE, encoding: 'br' } },
    'an error page': { '/': { body: PAGE, status: 500 } },
    'no HTML': { '/': { body: '{}', type: 'application/json' } },
  };
  for (const [name, routes] of Object.entries(cases)) {
    const page = await withServer(routes, (url) => checkDelivery(`${url}/`));
    assert.ok(page.errors.length > 0, name);
    assert.equal(exitCodeOf([page]), 3, name);
  }
  const gone = await withServer({}, (url) => url);
  assert.equal(exitCodeOf([await checkDelivery(`${gone}/`)]), 3);
});

test('redirects are followed and the final address is reported', async () => {
  const routes = { ...app('br'), '/start': { body: '', headers: { location: '/' }, status: 302 } };
  const page = await withServer(routes, (url) => checkDelivery(`${url}/start`));
  assert.match(page.finalUrl, /:\d+\/$/);
  assert.match(formatReport([page]), /\/start -> http/);
  const loop = await withServer({ '/': { body: '', headers: { location: '/' }, status: 302 } }, (url) => checkDelivery(`${url}/`));
  assert.match(loop.errors[0], /redirects/);
});

test('a heavy image is a notice only without srcset', async () => {
  const image = { body: Buffer.alloc(300 * 1024), type: 'image/png' };
  const size = 'width="8" height="8"';
  const body = `<img src="/big.png" ${size}><img src="/set.png" srcset="/set.png?w=640 640w" ${size}>`;
  const page = await withServer({ '/': { body }, '/big.png': image, '/set.png': image }, (url) => checkDelivery(`${url}/`));
  assert.equal(page.notices.length, 1);
  assert.match(page.notices[0], /300 KB without srcset .*big\.png/);
});

test('tags: quotes, bare attributes, ">" inside a value, &amp;', () => {
  assert.deepEqual(tags(`<IMG alt="a > b" src='/x?a=1&amp;b=2' hidden width=3>`, 'img'), [
    { alt: 'a > b', hidden: '', src: '/x?a=1&b=2', width: '3' },
  ]);
  assert.deepEqual(tags('<linker href="/x">', 'link'), []);
});

test('assetUrls: same origin only, no duplicates, no comments, no fonts', () => {
  const html = `<!-- <script src="/old.js"></script> -->
    <script src="/a.js"></script><script src="https://other.test/b.js"></script><script>inline()</script>
    <link rel="modulepreload" as="script" href="/a.js"><link rel="stylesheet" href="s.css">
    <link rel="preload" as="font" href="/f.woff2"><link rel="preload" as="style" href="/p.css"><link rel="icon" href="/i.svg">`;
  assert.deepEqual(assetUrls(html, 'https://app.test/sub/'), [
    'https://app.test/a.js',
    'https://app.test/sub/s.css',
    'https://app.test/p.css',
  ]);
});

test('relative addresses follow <base href>, as on every Angular page below the start page', async () => {
  const html = `<head><base href="/"><link rel="stylesheet" href="s.css"><script src="main.js"></script></head><img src="big.png" width="8" height="8">`;
  const routes = {
    '/big.png': { body: Buffer.alloc(300 * 1024), type: 'image/png' },
    '/main.js': { body: FILLER, encoding: 'br', type: 'text/javascript' },
    '/s.css': { body: FILLER, encoding: 'br', type: 'text/css' },
    '/shop/list': { body: html },
  };
  const page = await withServer(routes, (url) => checkDelivery(`${url}/shop/list`));
  assert.deepEqual([page.errors, page.findings, page.assets], [[], [], 2]);
  assert.match(page.notices.join(), /300 KB without srcset \(http:\/\/[^/]+\/big\.png\)/);

  const script = '<script src="a.js"></script>';
  const urls = (base) => assetUrls(base + script, 'https://app.test/shop/list');
  assert.deepEqual(urls(''), ['https://app.test/shop/a.js']);
  assert.deepEqual(urls('<base target="_blank"><base href="/x/"><base href="/y/">'), ['https://app.test/x/a.js']);
  assert.deepEqual(urls('<!-- <base href="/x/"> -->'), ['https://app.test/shop/a.js']);
  assert.deepEqual(urls('<base href="https://cdn.test/">'), []);
});

test('imageNotices: missing size, two prioritised images, prioritised and lazy', () => {
  const size = 'width="8" height="8"';
  assert.deepEqual(imageNotices(`<img src="/a.webp" ${size} fetchpriority="high"><img src="/b.webp" ${size} loading="lazy">`), []);
  assert.match(imageNotices('<img src="/a.webp" width="8">')[0], /without width and height/);
  const both = imageNotices(`<img ${size} fetchpriority="high"><img ${size} fetchpriority="high" loading="lazy">`);
  assert.equal(both.length, 2);
});

test('isDevServer and isLocal', () => {
  assert.ok(isDevServer('<script type="module" src="/_nuxt/@vite/client">'));
  assert.ok(!isDevServer('<script type="module" src="/_nuxt/B7x.js">'));
  assert.ok(isLocal('https://crm.localhost/') && isLocal('http://127.0.0.1:3001/'));
  assert.ok(!isLocal('https://localhost.example.com/') && !isLocal('https://example.com/'));
});

test('medianRun takes the middle run, the lower one of an even number', () => {
  const runs = (...scores) => scores.map((score) => ({ score }));
  assert.equal(medianRun(runs(100, 60, 90)).score, 90);
  assert.equal(medianRun(runs(80, 90)).score, 80);
  assert.equal(medianRun(runs(70)).score, 70);
});

test('readLighthouse: scores in percent, a failed run throws', () => {
  const report = { audits: { 'largest-contentful-paint': { numericValue: 1234 } }, categories: { performance: { score: 0.87 } } };
  assert.equal(readLighthouse(report).score, 87);
  assert.equal(readLighthouse(report).lcp, 1234);
  assert.throws(() => readLighthouse({ categories: { performance: { score: null } } }), /no performance score/);
  assert.throws(() => readLighthouse({ ...report, runtimeError: { code: 'NO_FCP', message: 'no paint' } }), /no paint/);
});

test('measure: the median decides about the minimum, a failure is incomplete', () => {
  const metrics = { accessibility: 100, bestPractices: 100, bytes: 1024, cls: 0, fcp: 1, lcp: 1, seo: 100, tbt: 0 };
  const newPage = () => ({ errors: [], finalUrl: 'http://localhost/', findings: [], notices: [], url: 'http://localhost/' });
  const scores = { desktop: [99, 99, 99], mobile: [95, 70, 88] };
  const taken = { desktop: 0, mobile: 0 };
  const page = newPage();
  measure(page, { minDesktop: 95, minMobile: 90, runs: 3 }, (_, device) => ({ ...metrics, score: scores[device][taken[device]++] }));
  assert.deepEqual(page.findings, ['Lighthouse performance mobile 88, at least 90 expected']);
  assert.match(formatReport([page]), /mobile .*88 \(runs 95, 70, 88\)/);

  const failed = newPage();
  measure(failed, { minDesktop: null, minMobile: null, runs: 1 }, () => {
    throw new Error('no Chrome');
  });
  assert.equal(exitCodeOf([failed]), 3);
});

test('measure: accessibility and transferred KB as limits, a missing value never passes', () => {
  const result = { accessibility: 97, bestPractices: 100, bytes: 500 * 1024, cls: 0, fcp: 1, lcp: 1, score: 100, seo: 100, tbt: 0 };
  const check = (values, limits) => {
    const page = { errors: [], finalUrl: 'http://localhost/', findings: [], notices: [], url: 'http://localhost/' };
    measure(page, { minDesktop: null, minMobile: null, runs: 1, ...limits }, () => ({ ...result, ...values }));
    return page.findings;
  };
  assert.deepEqual(check({}, { maxKb: 500, minAccessibility: 97 }), []);
  assert.deepEqual(check({}, { maxKb: 400, minAccessibility: 100 }), [
    'Lighthouse accessibility mobile 97, at least 100 expected',
    '500 KB transferred mobile, at most 400 KB expected',
    'Lighthouse accessibility desktop 97, at least 100 expected',
    '500 KB transferred desktop, at most 400 KB expected',
  ]);
  assert.equal(check({ accessibility: null, bytes: null }, { maxKb: 400, minAccessibility: 0 }).length, 4);
  assert.ok(parseArgs(['https://a.test', '--max-kb=400']).lighthouse && parseArgs(['https://a.test', '--min-accessibility=100']).lighthouse);
});

test('parseArgs: values, implied Lighthouse, usage errors', () => {
  const args = parseArgs(['https://app.test', '--min-mobile=90', '--runs', '5']);
  assert.deepEqual([args.urls, args.minMobile, args.runs, args.lighthouse], [['https://app.test/'], 90, 5, true]);
  assert.equal(parseArgs(['https://app.test']).lighthouse, false);
  for (const argv of [[], ['app.test'], ['file:///etc/passwd'], ['https://a.test', '--runs=0'], ['https://a.test', '--min-mobile'], ['https://a.test', '--nope']]) {
    assert.throws(() => parseArgs(argv), undefined, argv.join(' '));
  }
});

test('the command line returns the exit code', async () => {
  const run = (...args) =>
    new Promise((done) => {
      const child = spawn(process.execPath, [SCRIPT, ...args]);
      let output = '';
      child.stdout.on('data', (chunk) => (output += chunk));
      child.on('close', (code) => done({ code, output }));
    });
  await withServer(app(undefined), async (url) => {
    const { code, output } = await run(`${url}/`, '--json');
    assert.equal(code, 1);
    assert.equal(JSON.parse(output)[0].findings.length, 3);
  });
  await withServer(app('br'), async (url) => assert.equal((await run(`${url}/`)).code, 0));
  assert.equal((await run()).code, 3);
  assert.equal((await run('--help')).code, 0);
});

const BEFORE = { accessibility: 100, bytes: 400_000, cls: 0, failing: ['image-delivery-insight'], fcp: 1, lcp: 1, score: 97, tbt: 0 };
const speedPage = (url, mobile, version = 'lighthouse@13.8.0') => ({
  errors: [], finalUrl: url, findings: [], lighthouse: { mobile: { ...BEFORE, ...mobile } }, lighthouseVersion: version, notices: [], url,
});

test('compare: only a real deterioration is a finding, and it names what fails only now', () => {
  const cases = [
    [{ score: 92 }, 0],
    [{ score: 91 }, /performance 97 -> 91/],
    [{ bytes: 440_000 }, 0],
    [{ bytes: 440_001 }, /transferred 391 KB -> 430 KB/],
    [{ bytes: null }, /-> \?/],
    [{ accessibility: 96, failing: ['color-contrast', 'image-delivery-insight'] }, /accessibility 100 -> 96; failing only now: color-contrast$/],
  ];
  for (const [now, expected] of cases) {
    const page = speedPage('http://localhost:3901/a?x=1', now);
    compare(page, [speedPage('http://localhost:3902/a?x=1', {})]);
    if (expected === 0) assert.deepEqual(page.findings, [], JSON.stringify(now));
    else assert.match(page.findings.join(), expected);
  }
});

test('compare: a page that was slow before is no finding, a page without an earlier value meets the limits', () => {
  const slow = speedPage('http://localhost:3901/', { score: 60 });
  compare(slow, [speedPage('http://localhost:3902/', { score: 62 })]);
  assert.deepEqual(slow.findings, []);
  const fresh = speedPage('http://localhost:3901/new', { score: 89 });
  compare(fresh, [speedPage('http://localhost:3902/', {})]);
  assert.match(fresh.findings.join(), /mobile 89, at least 90/);
  const redirected = speedPage('http://localhost:3901/new', { score: 89 });
  compare(redirected, [{ ...speedPage('http://localhost:3902/new', { score: 90 }), finalUrl: 'http://localhost:3902/404' }]);
  assert.match(redirected.findings.join(), /at least 90/);
});

test('compare: values of another Lighthouse version are not compared', () => {
  const page = speedPage('http://localhost:3901/', { score: 10 });
  compare(page, [speedPage('http://localhost:3902/', {}, 'lighthouse@12.0.0')]);
  assert.equal(exitCodeOf([page]), 3);
  assert.deepEqual(page.findings, []);
});

test('readLighthouse: failing audits without the metrics; --compare implies Lighthouse and needs a readable file', () => {
  const report = {
    audits: { a: { score: 0 }, b: { score: 1 }, lcp: { score: 0.2 }, n: { score: null } },
    categories: { accessibility: { auditRefs: [{ id: 'a' }, { id: 'b' }], score: 0.9 }, performance: { auditRefs: [{ group: 'metrics', id: 'lcp' }, { id: 'n' }], score: 0.8 } },
  };
  assert.deepEqual(readLighthouse(report).failing, ['a']);
  assert.equal(parseArgs(['https://a.test', '--compare=x.json']).lighthouse, true);
  assert.throws(() => parseArgs(['https://a.test', '--compare']));
  assert.equal(spawnSync(process.execPath, [SCRIPT, 'http://localhost:9/', '--compare=missing.json'], { encoding: 'utf8' }).status, 3);
});
