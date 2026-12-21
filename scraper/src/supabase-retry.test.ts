import assert from 'node:assert/strict';
import { test, type TestContext } from 'node:test';
import { createClient } from '@supabase/supabase-js';
import { retryingFetch } from './supabase.js';

/** A real client, so the headers retryingFetch reads are the ones supabase-js sends. */
function client(t: TestContext, drops: number) {
  let calls = 0;
  t.mock.method(console, 'log', () => {});
  t.mock.method(globalThis, 'fetch', async () => {
    if (++calls <= drops) throw new TypeError('fetch failed');
    return new Response(null, { status: 201 });
  });
  const db = createClient('http://localhost', 'key', {
    auth: { persistSession: false },
    global: { fetch: (input, init) => retryingFetch(input, init, [0, 0, 0]) },
  });
  return { db, calls: () => calls };
}

test('an upsert is tried again when the connection drops', async (t) => {
  const { db, calls } = client(t, 2);
  const { error } = await db.from('notification_progress').upsert([{ token: 'a' }], { onConflict: 'token' });
  assert.equal(error, null);
  assert.equal(calls(), 3);
});

test('an upsert that never gets through still fails', async (t) => {
  const { db, calls } = client(t, Infinity);
  const { error } = await db.from('notification_progress').upsert([{ token: 'a' }]);
  assert.match(error!.message, /fetch failed/);
  assert.equal(calls(), 4);
});

test('a plain insert is never repeated: it may have been written', async (t) => {
  const { db, calls } = client(t, 1);
  const { error } = await db.from('notifications_sent').insert({ token: 'a' });
  assert.match(error!.message, /fetch failed/);
  assert.equal(calls(), 1);
});

test('a delete is repeated unless its count is used', async (t) => {
  const plain = client(t, 1);
  assert.equal((await plain.db.from('devices').delete().eq('token', 'a')).error, null);
  assert.equal(plain.calls(), 2);
  t.mock.restoreAll();
  const counted = client(t, 1);
  assert.ok((await counted.db.from('showtimes').delete({ count: 'exact' }).eq('id', 'a')).error);
  assert.equal(counted.calls(), 1);
});
