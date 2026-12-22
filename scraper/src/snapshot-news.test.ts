import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { SupabaseClient } from '@supabase/supabase-js';
import { currentNews } from './snapshot.js';

const NOW = Date.parse('2026-12-22T12:00:00Z');
const at = (hours: number) => new Date(NOW + hours * 3600_000).toISOString();
const minutes = (hours: number) => (NOW + hours * 3600_000) / 60_000;

/** A database with a notification log, shows first seen and the kept news file. */
function fake(log: any[], seen: any[], file: { text: string | null }) {
  const reads: string[] = [];
  const db = {
    from(table: string) {
      let rows = table === 'notification_log' ? log : seen;
      const query: any = {
        select: () => query, order: () => query,
        eq: (k: string, v: string) => { rows = rows.filter((r) => r[k] === v); return query; },
        gte: (k: string, v: string) => { rows = rows.filter((r) => r[k] >= v); return query; },
        gt: (k: string, v: string) => { rows = rows.filter((r) => r[k] > v); return query; },
        range: async (a: number, b: number) => {
          for (const r of rows.slice(a, b + 1)) reads.push(r.id);
          return { data: rows.slice(a, b + 1), error: null };
        },
      };
      return query;
    },
    storage: { from: () => ({
      download: async () => ({ data: file.text == null ? null : new Blob([file.text]) }),
      upload: async (_: string, body: Blob) => { file.text = await body.text(); return { error: null }; },
    }) },
  } as unknown as SupabaseClient;
  return { db, reads };
}
const sent = (id: string, hours: number, movie = id) => ({
  id, outcome: 'sent', run_at: at(hours), since: at(hours - 0.5), movie_id: movie, kind: 'shows', cinemas: ['c'],
});
const show = (id: string, movie: string, seenHours: number, startHours: number) => ({
  id, movie_id: movie, cinema_id: 'c', first_seen_at: at(seenHours), starts_at: at(startHours),
});

test('only new notifications are read, and the news equals a full rebuild', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: NOW });
  const log = [sent('old', -13.9 * 24), sent('kept', -20)];
  const seen = [show('s-old', 'old', -13.9 * 24 - 0.2, 100), show('s-soon', 'kept', -20.2, 1), show('s-later', 'kept', -20.2, 50)];
  const file = { text: null as string | null };
  await currentNews(fake(log, seen, file).db);

  t.mock.timers.setTime(NOW + 5 * 3600_000); // "old" is past two weeks, "s-soon" started
  log.push(sent('new', 4.9));
  seen.push(show('s-new', 'new', 4.7, 60));
  const { db, reads } = fake(log, seen, file);
  const news = await currentNews(db);
  assert.deepEqual(reads, ['new', 's-new']);
  assert.deepEqual(news, await currentNews(fake(log, seen, { text: null }).db));
  assert.deepEqual(news.map((n) => [n.m, n.s]), [['new', { c: [minutes(60)] }], ['kept', { c: [minutes(50)] }]]);
});

test('rows of a run written after a rebuild in the middle of it are not lost or doubled', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: NOW });
  const log = [sent('first', -0.05, 'a')];
  const file = { text: null as string | null };
  await currentNews(fake(log, [], file).db);
  log.push({ ...sent('second', -0.05, 'a'), cinemas: ['d'] }, sent('third', -0.05, 'b'));
  t.mock.timers.setTime(NOW + 40 * 60_000);
  const news = await currentNews(fake(log, [], file).db);
  assert.deepEqual(news.map((n) => [n.m, n.c]).sort(), [['a', ['c', 'd']], ['b', ['c']]]);
});

test('a broken kept file is worked out again in full', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: NOW });
  const news = await currentNews(fake([sent('x', -100)], [], { text: '{"news":' }).db);
  assert.deepEqual(news.map((n) => n.m), ['x']);
});
