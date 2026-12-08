import assert from 'node:assert/strict';
import { test } from 'node:test';

import { handleRequest, matchRoute } from '../src/worker.js';

const ENV = { TMDB_API_KEY: 'test-key-not-real' };

function mockUpstream(calls, body = { results: [] }, status = 200) {
  return async (url) => {
    calls.push(url);
    return new Response(JSON.stringify(body), { status });
  };
}

test('route matching aligns with app worker URIs', () => {
  assert.equal(matchRoute('/tmdb/search/multi').kind, 'search');
  assert.equal(matchRoute('/tmdb/movie/42').upstreamPath, '/3/movie/42');
  assert.equal(matchRoute('/tmdb/tv/7').upstreamPath, '/3/tv/7');
  assert.equal(matchRoute('/tmdb/tv/7/season/2').upstreamPath, '/3/tv/7/season/2');
  assert.equal(matchRoute('/tmdb/configuration').kind, 'configuration');
  assert.equal(matchRoute('/tmdb/person/1'), null);
  assert.equal(matchRoute('/3/search/multi'), null);
  assert.equal(matchRoute('/tmdb/movie/abc'), null);
});

test('search injects secret key, forces include_adult=false, strips client api_key', async () => {
  const calls = [];
  const res = await handleRequest(
    new Request('https://w.example/tmdb/search/multi?query=%E5%87%A1%E4%BA%BA&api_key=client-key'),
    ENV,
    { fetchImpl: mockUpstream(calls), cache: null },
  );
  assert.equal(res.status, 200);
  const upstream = new URL(calls[0]);
  assert.equal(upstream.origin + upstream.pathname, 'https://api.themoviedb.org/3/search/multi');
  assert.equal(upstream.searchParams.get('api_key'), 'test-key-not-real');
  assert.equal(upstream.searchParams.get('include_adult'), 'false');
  assert.equal(upstream.searchParams.get('query'), '凡人');
});

test('detail append_to_response whitelist drops extras', async () => {
  const calls = [];
  await handleRequest(
    new Request('https://w.example/tmdb/tv/7?append_to_response=credits,videos,images'),
    ENV,
    { fetchImpl: mockUpstream(calls, { id: 7 }), cache: null },
  );
  const upstream = new URL(calls[0]);
  assert.equal(upstream.searchParams.get('append_to_response'), 'credits,images');
});

test('missing secret returns 503 without leaking config', async () => {
  const res = await handleRequest(
    new Request('https://w.example/tmdb/search/multi?query=x'),
    {},
    { fetchImpl: mockUpstream([]), cache: null },
  );
  assert.equal(res.status, 503);
  assert.deepEqual(await res.json(), { error: 'tmdb_key_not_configured' });
});

test('unknown route 404, non-GET 405, healthz reports key presence only', async () => {
  const deps = { fetchImpl: mockUpstream([]), cache: null };
  assert.equal(
    (await handleRequest(new Request('https://w.example/nope'), ENV, deps)).status,
    404,
  );
  assert.equal(
    (
      await handleRequest(
        new Request('https://w.example/tmdb/search/multi', { method: 'POST' }),
        ENV,
        deps,
      )
    ).status,
    405,
  );
  const health = await handleRequest(new Request('https://w.example/healthz'), ENV, deps);
  assert.deepEqual(await health.json(), { ok: true, keyConfigured: true });
});

test('cache hit short-circuits upstream', async () => {
  const store = new Map();
  const cache = {
    async match(req) {
      const hit = store.get(req.url);
      return hit ? hit.clone() : undefined;
    },
    async put(req, res) {
      store.set(req.url, res);
    },
  };
  const calls = [];
  const deps = { fetchImpl: mockUpstream(calls), cache };
  const req = () => new Request('https://w.example/tmdb/search/multi?query=x');
  assert.equal((await handleRequest(req(), ENV, deps)).status, 200);
  assert.equal((await handleRequest(req(), ENV, deps)).status, 200);
  assert.equal(calls.length, 1);
  assert.ok(![...store.keys()][0].includes('api_key'));
});

test('upstream failure maps to 502', async () => {
  const res = await handleRequest(
    new Request('https://w.example/tmdb/search/multi?query=x'),
    ENV,
    {
      fetchImpl: async () => {
        throw new Error('down');
      },
      cache: null,
    },
  );
  assert.equal(res.status, 502);
});
