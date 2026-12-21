import assert from 'node:assert/strict';
import { afterEach, test } from 'node:test';
import { HallLookup, LookupBlocked } from './elcinema.js';

const realFetch = globalThis.fetch;
afterEach(() => { globalThis.fetch = realFetch; });

test("outside Egypt elCinema's lookup is blocked once, and not asked again that run", async () => {
  let posts = 0;
  globalThis.fetch = (async (_url: string, init?: RequestInit) => {
    if (init?.method !== 'POST') {
      return new Response('<meta name="csrf-token" content="t0k">', { headers: { 'content-type': 'text/html', 'set-cookie': 's=1; path=/' } });
    }
    posts++;
    return new Response('<h1>This service is not available for your current location!</h1>', { headers: { 'content-type': 'text/html' } });
  }) as typeof fetch;
  const lookup = new HallLookup();
  await assert.rejects(lookup.screens('1', '3101080', '2026-12-21'), LookupBlocked);
  assert.equal(lookup.blocked, true);
  await assert.rejects(lookup.screens('2', '3101080', '2026-12-21'), LookupBlocked);
  assert.equal(posts, 1);
});

test('in Egypt the lookup answers each time with its screen', async () => {
  globalThis.fetch = (async (_url: string, init?: RequestInit) => {
    if (init?.method !== 'POST') return new Response('<meta name="csrf-token" content="t0k">', { headers: { 'content-type': 'text/html' } });
    const type = new URLSearchParams(String(init.body)).get('data[type]');
    const body = type === 'times' ? [{ value: '2026-12-21 18:00:00', category: '2d' }] : [{ screen_id: 1290008 }];
    return Response.json(body);
  }) as typeof fetch;
  const lookup = new HallLookup();
  assert.deepEqual([...(await lookup.screens('1', '3101080', '2026-12-21'))], [['18:00', '1290008']]);
  assert.equal(lookup.blocked, false);
});
