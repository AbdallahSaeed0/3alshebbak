import assert from 'node:assert/strict';
import { test } from 'node:test';
import { alertData, alertFor, announceable, dayName, digest, eachLimit, message, NotificationLog, showCount, type Seen } from './notify.js';

const show = (business_date: string, cinema_id = 'scene:cfc', time = '19:00'): Seen => ({
  movie_id: 'tmdb:1',
  cinema_id,
  business_date,
  starts_at: `${business_date}T${time}:00+02:00`,
});

test('nothing new, nothing to say', () => {
  assert.equal(alertFor([], [show('2026-11-05')]), null);
});

test('the first showtimes at my cinemas open booking', () => {
  assert.deepEqual(alertFor([show('2026-11-05'), show('2026-11-06')], []), {
    kind: 'opened',
    cinemas: ['scene:cfc'],
  });
});

test('a week added is new days, up to the last one', () => {
  const before = [show('2026-11-05'), show('2026-11-06')];
  const fresh = [show('2026-11-13'), show('2026-11-12'), show('2026-11-06')];
  assert.deepEqual(alertFor(fresh, before), { kind: 'days', cinemas: ['scene:cfc'], lastDay: '2026-11-13' });
});

test('a day already on sale at one cinema is new at another', () => {
  const alert = alertFor([show('2026-11-05', 'vox:cfc')], [show('2026-11-05')]);
  assert.equal(alert?.kind, 'days');
  assert.deepEqual(alert?.cinemas, ['vox:cfc']);
});

test("a listing-only cinema's nightly new day is no news", () => {
  // elCinema lists a week ahead: at midnight 23 Dec appears after 17–22.
  const listing = (id: string) => id !== 'elcinema:city-stars';
  const before = [show('2026-12-17', 'elcinema:city-stars'), show('2026-12-22', 'elcinema:city-stars')];
  assert.equal(alertFor([show('2026-12-23', 'elcinema:city-stars')], before, listing), null);
  // A cinema with booking still gets its new days, alone in the alert.
  assert.deepEqual(alertFor(
    [show('2026-12-23', 'elcinema:city-stars'), show('2026-12-24', 'vox:cfc')],
    [...before, show('2026-12-20', 'vox:cfc')], listing,
  ), { kind: 'days', cinemas: ['vox:cfc'], lastDay: '2026-12-24' });
  // The film reaching a listing-only cinema is it being out there…
  const atVox = [show('2026-12-17', 'vox:cfc'), show('2026-12-20', 'vox:cfc')];
  const out = alertFor([show('2026-12-17', 'elcinema:city-stars'), show('2026-12-18', 'elcinema:city-stars')], atVox, listing);
  assert.deepEqual(out, { kind: 'opened', cinemas: ['elcinema:city-stars'] });
  assert.equal(message(out!, 'Clayface', (id) => id, listing).title, '🎬 «Clayface» نزل');
  // …unless booking also runs further where tickets are sold.
  assert.deepEqual(alertFor(
    [show('2026-12-17', 'elcinema:city-stars'), show('2026-12-21', 'vox:cfc')], atVox, listing,
  ), { kind: 'days', cinemas: ['vox:cfc'], lastDay: '2026-12-21' });
  // More shows on a day it already listed are still news.
  assert.deepEqual(alertFor([show('2026-12-22', 'elcinema:city-stars', '23:00')], before, listing), {
    kind: 'shows', cinemas: ['elcinema:city-stars'], count: 1,
  });
});

test('more showtimes on days already on sale', () => {
  const before = [show('2026-11-05'), show('2026-11-06')];
  assert.deepEqual(alertFor([show('2026-11-05', 'scene:cfc', '22:00'), show('2026-11-06', 'scene:cfc', '22:00')], before), {
    kind: 'shows',
    cinemas: ['scene:cfc'],
    count: 2,
  });
});

test("an evening show added today, after the day's earlier shows started, is new shows", () => {
  // Earlier runs saw today's afternoon show (now started) and later days.
  const before = [show('2026-12-05', 'premiere:arkan', '17:15'), show('2026-12-06', 'premiere:arkan', '17:15')];
  const fresh = [show('2026-12-05', 'premiere:arkan', '19:30'), show('2026-12-06', 'premiere:arkan', '19:30')];
  assert.deepEqual(alertFor(fresh, before), { kind: 'shows', cinemas: ['premiere:arkan'], count: 2 });
});

test('a show moved to another time is not news', () => {
  const before = [{ ...show('2026-12-04', 'scene:cfc', '21:30'), dropped: true }, show('2026-12-05')];
  assert.equal(alertFor([show('2026-12-04', 'scene:cfc', '21:45')], before), null);
});

test('a moved show and a really new one: only the new one counts', () => {
  const before = [{ ...show('2026-12-04', 'scene:cfc', '21:30'), dropped: true }, show('2026-12-05')];
  const fresh = [show('2026-12-04', 'scene:cfc', '22:00'), show('2026-12-04', 'scene:cfc', '15:00')];
  assert.deepEqual(alertFor(fresh, before), { kind: 'shows', cinemas: ['scene:cfc'], count: 1 });
});

test('a show near one still listed is new: a second hall', () => {
  const before = [show('2026-12-05', 'scene:cfc', '15:15')];
  assert.deepEqual(alertFor([show('2026-12-05', 'scene:cfc', '15:00')], before), { kind: 'shows', cinemas: ['scene:cfc'], count: 1 });
});

test('a day filled in before the last day on sale is new shows, not "booking until" that day', () => {
  const before = [show('2026-12-05'), show('2026-12-09')];
  assert.deepEqual(alertFor([show('2026-12-07')], before), { kind: 'shows', cinemas: ['scene:cfc'], count: 1 });
});

test('the same show listed by another source is not news', () => {
  // VOX's presale copy of a show, then elCinema's: same cinema, same start.
  const before = [show('2026-12-16', 'elcinema:mall-of-egypt')];
  const fresh = [{ ...show('2026-12-16', 'elcinema:mall-of-egypt'), starts_at: '2026-12-16T17:00:00Z' }];
  assert.equal(alertFor(fresh, before), null);
});

test('the messages read naturally', () => {
  const label = (id: string) => ({ 'scene:cfc': 'سين · كايرو فستيفال سيتي', 'vox:cfc': 'ڤوكس' })[id] ?? id;
  assert.deepEqual(message({ kind: 'opened', cinemas: ['scene:cfc'] }, 'Clayface', label), {
    title: '🎟 تذاكر «Clayface» نزلت',
    body: 'الحجز فتح في سين · كايرو فستيفال سيتي',
  });
  // A cinema that only lists the film (no booking link) doesn't open booking:
  // the film is out there (Avengers at Galaxy El Gezeera Plaza, 16 Dec).
  assert.deepEqual(message({ kind: 'opened', cinemas: ['scene:cfc'] }, 'Clayface', label, () => false), {
    title: '🎬 «Clayface» نزل',
    body: 'بقى معروض في سين · كايرو فستيفال سيتي',
  });
  // One cinema with booking is enough for "tickets are out".
  assert.equal(
    message({ kind: 'opened', cinemas: ['scene:cfc', 'vox:cfc'] }, 'Clayface', label, (id) => id === 'vox:cfc').title,
    '🎟 تذاكر «Clayface» نزلت',
  );
  assert.equal(
    message({ kind: 'days', cinemas: ['scene:cfc', 'vox:cfc'], lastDay: '2026-11-12' }, 'Clayface', label).body,
    'الحجز بقى لحد الخميس 12 نوفمبر في سين · كايرو فستيفال سيتي وسينما كمان',
  );
  assert.equal(
    message({ kind: 'shows', cinemas: ['vox:cfc'], count: 3 }, 'Clayface', label).body,
    '3 حفلات جديدة في ڤوكس',
  );
});

test('days and counts in Egyptian Arabic', () => {
  assert.equal(dayName('2026-11-12'), 'الخميس 12 نوفمبر');
  assert.equal(showCount(1), 'حفلة جديدة');
  assert.equal(showCount(2), 'حفلتين جداد');
  assert.equal(showCount(7), '7 حفلات جديدة');
  assert.equal(showCount(14), '14 حفلة جديدة');
});

test('a phone hearing about every film gets one digest for many', () => {
  assert.deepEqual(digest(['Godzilla', 'Dune', 'Hope', 'Verity']), {
    title: '🎬 مواعيد جديدة لـ4 أفلام',
    body: '«Godzilla» و«Dune» وفيلمين كمان',
  });
  assert.equal(digest(['A', 'B', 'C', 'D', 'E']).body, '«A» و«B» و3 أفلام كمان');
});

test('a log that cannot be written never stops the run', async () => {
  const broken = { from: () => ({ insert: async () => ({ error: { message: 'relation does not exist' } }) }) };
  const log = new NotificationLog(broken as never, '2026-11-06T12:00:00Z');
  log.add({ movie_id: 'tmdb:1', film: 'Clayface', device: 'abcd1234', outcome: 'sent', kind: 'opened' });
  await log.flush();
  assert.equal(log.rows.length, 0);
});

test('the log is written as it goes, so a cancelled run keeps what it sent', async () => {
  const inserted: number[] = [];
  const pruned: string[][] = [];
  const db = {
    from: (table: string) => ({
      insert: async (rows: unknown[]) => (inserted.push(rows.length), { error: null }),
      delete: () => {
        const call = [table];
        pruned.push(call);
        const query = {
          lt: (column: string, value: string) => (call.push(`${column} < ${value}`), query),
          neq: (column: string, value: string) => (call.push(`${column} != ${value}`), query),
          then: (done: (r: unknown) => unknown) => Promise.resolve({ error: null }).then(done),
        };
        return query;
      },
    }),
  };
  const log = new NotificationLog(db as never, '2026-11-20T12:00:00Z');
  log.add({ movie_id: 'tmdb:1', film: 'Clayface', device: 'abcd1234', outcome: 'sent', kind: 'opened' });
  await log.flush();
  assert.deepEqual(inserted, [1]); // on the database before the run ends
  await log.flush(); // nothing new: no empty insert
  log.add({ movie_id: 'tmdb:2', film: 'Hope', device: 'efgh5678', outcome: 'daily_limit' });
  log.add({ movie_id: 'tmdb:3', film: 'Wildwood', device: 'efgh5678', outcome: 'sent', kind: 'days' });
  assert.equal(pruned.length, 0);
  await log.close();
  assert.deepEqual(inserted, [1, 2]);
  // What was sent stays two weeks (the app's news and inbox are built from it).
  assert.deepEqual(pruned, [
    ['notification_log', 'run_at < 2026-11-06T12:00:00.000Z'],
    ['notification_log', 'run_at < 2026-11-17T12:00:00.000Z', 'outcome != sent'],
    ['notifications_sent', 'sent_on < 2026-11-13'],
  ]);
});

test('a notification says which films, where and since when, for the app to show', () => {
  const data = alertData(
    [{ movieId: 'tmdb:1003596', alert: { kind: 'shows', cinemas: ['elcinema:americana-plaza'], count: 15 } }],
    '2026-11-09T02:23:00.000Z',
    '2026-11-09T10:23:00.000Z',
  );
  assert.deepEqual(data, {
    type: 'alert',
    films: '[{"m":"tmdb:1003596","k":"shows","c":["elcinema:americana-plaza"]}]',
    since: '2026-11-09T02:23:00.000Z',
    until: '2026-11-09T10:23:00.000Z',
  });
  for (const v of Object.values(data)) assert.equal(typeof v, 'string'); // FCM data is strings only
});

test('a huge digest stays under the FCM size limit', () => {
  const cinemas = Array.from({ length: 40 }, (_, i) => `elcinema:some-long-cinema-name-${i}`);
  const many = Array.from({ length: 30 }, (_, i) => ({ movieId: `tmdb:${100000 + i}`, alert: { kind: 'opened' as const, cinemas } }));
  const films = JSON.parse(alertData(many, 'a', 'b').films);
  assert.equal(films.length, 30);
  assert.equal(films[0].c, undefined); // cinemas dropped, films kept
  const huge = Array.from({ length: 400 }, (_, i) => ({ movieId: `tmdb:${100000 + i}`, alert: { kind: 'opened' as const, cinemas } }));
  const data = alertData(huge, 'a', 'b');
  assert.ok(data.films.length <= 3000);
  assert.ok(JSON.parse(data.films).length > 50);
});

test('before the inbox migration, the log is still written without its window', async () => {
  const written: Record<string, unknown>[][] = [];
  const db = {
    from: () => ({
      insert: async (rows: Record<string, unknown>[]) => {
        if (rows.some((r) => 'since' in r)) return { error: { message: "Could not find the 'since' column of 'notification_log'" } };
        written.push(rows);
        return { error: null };
      },
    }),
  };
  const log = new NotificationLog(db as never, '2026-11-10T09:00:00Z');
  log.add({ movie_id: 'tmdb:1', device: 'abcd1234', outcome: 'sent', since: '2026-11-10T08:00:00Z' });
  await log.flush();
  log.add({ movie_id: 'tmdb:2', device: 'abcd1234', outcome: 'sent', since: '2026-11-10T08:00:00Z' });
  await log.flush();
  assert.equal(written.length, 2);
  assert.ok(written.every((rows) => rows.every((r) => !('since' in r))));
});

test('phones are handled a few at a time, every one of them', async () => {
  let running = 0, most = 0;
  const done: number[] = [];
  await eachLimit([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 3, async (n) => {
    running++;
    most = Math.max(most, running);
    await new Promise((r) => setTimeout(r, 5));
    done.push(n);
    running--;
  });
  assert.equal(most, 3);
  assert.deepEqual(done.sort((a, b) => a - b), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
});

test('after a failure no new phone starts, and the error comes out', async () => {
  const started: number[] = [];
  await assert.rejects(
    eachLimit([1, 2, 3, 4, 5], 1, async (n) => {
      started.push(n);
      if (n === 2) throw new Error('boom');
    }),
    /boom/,
  );
  assert.deepEqual(started, [1, 2]);
});

test('a show listed but not on sale is kept out of the alerts until it is', () => {
  assert.equal(announceable({ bookable: false }), false);
  assert.equal(announceable({ bookable: true }), true);
  // Sources that don't say are bookable, as before.
  assert.equal(announceable({}), true);
});
