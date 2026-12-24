import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { SupabaseClient } from '@supabase/supabase-js';
import { Fcm } from './fcm.js';
import { notifyDrops, saveNotificationProgress } from './notify.js';

test('a failed device retries after Cairo midnight without replaying successful devices', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: new Date('2026-11-02T21:50:00Z') });
  const reserved = new Set<string>();
  let checkpoints = 0;
  let attempts = 0;
  const progress = new Map<string, unknown>();
  const row = { movie_id: 'film', cinema_id: 'cinema', business_date: '2099-01-01', starts_at: '2099-01-01T19:00:00Z', first_seen_at: '2026-11-02T21:40:00Z' };
  const db = {
    from(table: string) {
      let operation = 'select';
      let previous = false;
      let fresh = false;
      let counting = false;
      let upsertRow: any;
      let insertRow: any;
      const filters: Record<string, string> = {};
      const result = () => {
        if (table === 'notification_progress') {
          for (const r of [upsertRow ?? []].flat()) progress.set(r.token, r);
          return { data: [...progress.values()], error: null };
        }
        if (table === 'notifications_sent') {
          if (operation === 'select') {
            const data = [...reserved].filter((k) => k.endsWith(`|${filters.sent_on}`)).map((k) => ({ token: k.split('|')[0], movie_id: 'film' }));
            return { data, error: null };
          }
          const value = insertRow ?? filters;
          const key = `${value.token}|${value.sent_on}`;
          if (operation === 'delete') { reserved.delete(key); return { error: null }; }
          if (reserved.has(key)) return { error: { code: '23505' } };
          reserved.add(key);
          return { error: null };
        }
        if (table === 'scrape_runs') {
          if (operation === 'insert') checkpoints++;
          return { data: [], error: null };
        }
        // The cinema was seen before this run: not a newly added one.
        if (table === 'showtimes_seen' && counting) return { count: 1, error: null };
        if (table === 'showtimes_seen') return { data: previous ? [] : [row], error: null };
        if (table === 'devices') return { data: ['healthy', 'test'].map(token => ({ token, following: ['film'], cinemas: ['cinema'] })), error: null };
        return { data: [], error: null };
      };
      const query: any = {
        select: (_: string, opts?: { count?: string }) => { if (opts?.count) counting = true; return query; }, eq: (key: string, value: string) => { filters[key] = value; return query; }, order: () => query,
        gte: () => { fresh = true; return query; }, gt: () => query, in: () => query, not: () => query, neq: () => query, overlaps: () => query,
        lt: (column: string) => { if (column === 'first_seen_at' && !fresh) previous = true; return query; },
        insert: (row: unknown) => { operation = 'insert'; insertRow = row; return query; },
        upsert: (row: unknown) => { upsertRow = row; return query; },
        delete: () => { operation = 'delete'; return query; },
        range: async () => result(), limit: async () => result(),
        then: (resolve: (value: unknown) => unknown, reject: (error: unknown) => unknown) => Promise.resolve(result()).then(resolve, reject),
      };
      return query;
    },
  } as unknown as SupabaseClient;
  const original = Fcm.fromEnv;
  const delivered: string[] = [];
  Fcm.fromEnv = () => ({ send: async ({token}: {token: string}) => {
    attempts++;
    if (token === 'test' && attempts === 2) throw new Error('temporary outage');
    delivered.push(token);
  } }) as unknown as Fcm;
  try {
    await assert.rejects(notifyDrops(db, '2026-11-02T00:00:00Z'), /checkpoint retained/);
    assert.equal(reserved.has('test|2026-11-02'), false);
    assert.equal(checkpoints, 0);
    assert.deepEqual(delivered, ['healthy']);
    t.mock.timers.setTime(new Date('2026-11-02T22:10:00Z').getTime());
    await notifyDrops(db, '2026-11-02T00:00:00Z');
    assert.equal(attempts, 3);
    assert.deepEqual(delivered, ['healthy', 'test']);
    assert.equal(checkpoints, 1);
    await notifyDrops(db, '2026-11-02T00:00:00Z');
    assert.equal(attempts, 3);
  } finally {
    Fcm.fromEnv = original;
  }
});

test('progress for a phone removed during the run is dropped, the rest is saved', async () => {
  const saved: { token: string }[][] = [];
  const db = {
    from(table: string) {
      if (table === 'devices') {
        return { select: () => ({ in: async () => ({ data: [{ token: 'alive' }], error: null }) }) };
      }
      return {
        upsert: async (rows: { token: string }[]) => {
          if (rows.some((r) => r.token !== 'alive')) {
            return { error: { code: '23503', message: 'violates foreign key constraint "notification_progress_token_fkey"' } };
          }
          saved.push(rows);
          return { error: null };
        },
      };
    },
  } as unknown as SupabaseClient;
  const at = '2026-12-21T17:13:00Z';
  await saveNotificationProgress(db, [
    { token: 'alive', movie_id: 'a', checked_through: at },
    { token: 'gone', movie_id: 'a', checked_through: at },
    { token: 'alive', movie_id: 'b', checked_through: at },
  ]);
  assert.deepEqual(saved.flat().map((r: any) => `${r.token}|${r.movie_id}`), ['alive|a', 'alive|b']);
});

test('phones are looked up a few at a time, so the URL stays short enough', async () => {
  const saved: string[] = [];
  const db = {
    from: (table: string) => table === 'devices'
      ? { select: () => ({ in: async (_: string, tokens: string[]) => tokens.length > 100
          ? { data: null, error: { message: 'URI too long' } }
          : { data: tokens.filter((t) => t !== 'phone7').map((token) => ({ token })), error: null } }) }
      : { upsert: async (rows: { token: string }[]) => {
          if (rows.some((r) => r.token === 'phone7')) return { error: { code: '23503', message: 'foreign key' } };
          saved.push(...rows.map((r) => r.token));
          return { error: null };
        } },
  } as unknown as SupabaseClient;
  const rows = Array.from({ length: 700 }, (_, i) => ({ token: `phone${i}`, movie_id: 'm', checked_through: '2026-12-24T00:00:00Z' }));
  await saveNotificationProgress(db, rows);
  assert.equal(saved.length, 699);
  assert.equal(saved.includes('phone7'), false);
});

test('progress errors other than a removed phone still fail the run', async () => {
  const db = {
    from: () => ({ upsert: async () => ({ error: { code: '57014', message: 'statement timeout' } }) }),
  } as unknown as SupabaseClient;
  await assert.rejects(
    saveNotificationProgress(db, [{ token: 't', movie_id: 'm', checked_through: '2026-12-21T00:00:00Z' }]),
    /statement timeout/,
  );
});
