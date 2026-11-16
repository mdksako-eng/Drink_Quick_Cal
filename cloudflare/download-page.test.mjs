// cloudflare/download-page.test.mjs
// The Worker's one job has three ways to reach the installation file, and a fallback that must never
// be reached by accident. This pins every one of them.
//
// Why it exists: the route used to assume the file's home was publicly readable, so the day the
// repository went private every download answered "temporarily unavailable" while the release, the
// asset, its size and the address were all intact. A ladder nobody tests is three assumptions.
//
// Run with:  node --test cloudflare/
//
// The script is an ES module sitting in a CommonJS package, so it is imported through a data URL
// rather than by path. That is the only reason for the readFileSync below.
import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('./download-page.js', import.meta.url), 'utf8');
const worker = (await import('data:text/javascript,' + encodeURIComponent(source))).default;

const APK = 'https://drink-quick-cal.example/app-release.apk';
const UPSTREAM = 'https://github.com/o/r/releases/download/v1.1.0-build3/app-release.apk';
const ASSET_API = 'https://api.github.com/repos/o/r/releases/assets/9';

function apkRequest(method = 'GET') {
  return new Request(APK, { method });
}

/// Stand-in for global fetch that records every call, and fails loudly on an unexpected one.
function withFetch(handlers) {
  const calls = [];
  globalThis.fetch = async (url, init = {}) => {
    calls.push({ url: String(url), init });
    for (const [fragment, reply] of handlers) {
      if (String(url).includes(fragment)) return reply();
    }
    throw new Error('unexpected fetch: ' + url);
  };
  return calls;
}

const releaseWithAsset = () =>
  new Response(JSON.stringify({ assets: [{ name: 'app-release.apk', url: ASSET_API }] }), {
    status: 200,
    headers: { 'content-type': 'application/json' },
  });

test('R2 is preferred, and nothing else is even asked', async () => {
  const calls = withFetch([]); // any fetch at all would throw
  const env = {
    APK_BUCKET: { get: async () => ({ body: 'from-r2', size: 86660258 }) },
    APK_TOKEN: 'never-used',
    APK_REPO: 'o/r',
    APK_RELEASE_TAG: 'v1.1.0-build3',
    APK_UPSTREAM: UPSTREAM,
  };
  const response = await worker.fetch(apkRequest(), env);
  assert.equal(response.status, 200);
  assert.equal(await response.text(), 'from-r2');
  assert.match(response.headers.get('content-disposition'), /app-release\.apk/);
  assert.equal(calls.length, 0);
});

test('a PRIVATE repository still serves: release lookup, then octet-stream', async () => {
  const calls = withFetch([
    ['/releases/tags/', releaseWithAsset],
    [ASSET_API, () => new Response('apk-bytes', { status: 200 })],
  ]);
  const env = {
    APK_TOKEN: 'ghp_readonly',
    APK_REPO: 'mdksako-eng/Drink_Quick_Cal',
    APK_RELEASE_TAG: 'v1.1.0-build3',
    APK_UPSTREAM: UPSTREAM,
  };
  const response = await worker.fetch(apkRequest(), env);

  assert.equal(response.status, 200);
  assert.equal(await response.text(), 'apk-bytes');
  assert.equal(calls.length, 2, 'the asset is asked for only after the release lookup');

  // The lookup names the release by TAG, so publishing a build changes one word instead of a
  // numeric asset id that every upload invalidates.
  assert.match(calls[0].url, /releases\/tags\/v1\.1\.0-build3$/);
  assert.equal(calls[0].init.headers.authorization, 'Bearer ghp_readonly');
  assert.ok(calls[0].init.headers['user-agent'], 'GitHub refuses a request with no User-Agent');

  // The bytes come from the API address with octet-stream: the release's own web URL answers 404
  // for a private repository even when a token is sent.
  assert.equal(calls[1].url, ASSET_API);
  assert.equal(calls[1].init.headers.accept, 'application/octet-stream');
  assert.equal(calls[1].init.headers.authorization, 'Bearer ghp_readonly');

  // Never remember a failure: a cached 404 would outlive the problem that caused it.
  assert.equal(calls[0].init.cache, 'no-store');
  assert.equal(calls[1].init.cache, 'no-store');
});

test('a tag whose release has no asset falls through to the plain address', async () => {
  const calls = withFetch([
    ['/releases/tags/', () => new Response(JSON.stringify({ assets: [] }), { status: 200 })],
    [UPSTREAM, () => new Response('from-upstream', { status: 200 })],
  ]);
  const env = { APK_TOKEN: 't', APK_REPO: 'o/r', APK_RELEASE_TAG: 'v1', APK_UPSTREAM: UPSTREAM };
  const response = await worker.fetch(apkRequest(), env);

  assert.equal(response.status, 200);
  assert.equal(await response.text(), 'from-upstream');
  assert.equal(calls.length, 2);
});

test('with no token the plain address is used — right while the file is public', async () => {
  const calls = withFetch([[UPSTREAM, () => new Response('public-bytes', { status: 200 })]]);
  const response = await worker.fetch(apkRequest(), { APK_UPSTREAM: UPSTREAM });

  assert.equal(response.status, 200);
  assert.equal(await response.text(), 'public-bytes');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].init.method, 'GET');
});

test('every way failing sends the shop to the page, not to plain text', async () => {
  const notFound = () => new Response('nope', { status: 404 });
  withFetch([
    ['/releases/tags/', notFound],
    [ASSET_API, notFound],
    [UPSTREAM, notFound],
  ]);
  const env = {
    APK_TOKEN: 't',
    APK_REPO: 'o/r',
    APK_RELEASE_TAG: 'v1',
    APK_UPSTREAM: UPSTREAM,
  };
  const response = await worker.fetch(apkRequest(), env);

  // The page owns the wording, in both languages, and carries the retry.
  assert.equal(response.status, 302);
  assert.match(response.headers.get('location'), /\?download=unavailable$/);
});

test('a HEAD is fetched as a GET, and answers with no body', async () => {
  const calls = withFetch([[UPSTREAM, () => new Response('bytes', { status: 200 })]]);
  const response = await worker.fetch(apkRequest('HEAD'), { APK_UPSTREAM: UPSTREAM });

  assert.equal(response.status, 200);
  assert.equal(await response.text(), '', 'a HEAD carries no body');
  assert.equal(calls[0].init.method, 'GET', 'not every far end answers HEAD');
});

test('anything that is not the APK is still served as a static asset', async () => {
  const calls = withFetch([]); // a fetch here would throw
  const env = { ASSETS: { fetch: async () => new Response('the page', { status: 200 }) } };
  const response = await worker.fetch(new Request('https://x.example/logo.png'), env);

  assert.equal(await response.text(), 'the page');
  assert.equal(calls.length, 0);
});
