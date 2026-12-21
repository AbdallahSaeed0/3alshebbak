import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { ScrapeResult, Showtime } from './model.js';
import { borrowPrices, borrowPricesFromDb, leaveToOwnSites, ownSiteCinemas } from './own-site.js';

const p90 = 'elcinema:premiere-point90';
const show = (filmId: string, date: string, time: string, cinemaId = p90): Showtime => ({
  cinemaId, filmId, businessDate: date, start: `${date}T${time}:00+02:00`, format: 'Standard',
});
const result = (source: ScrapeResult['source'], showtimes: Showtime[]): ScrapeResult => ({
  source, fetchedAt: '2026-11-15T10:00:00Z', cinemas: [], films: [], showtimes, warnings: [],
});
const left = (r: ScrapeResult) => r.showtimes.map((s) => `${s.cinemaId} ${s.businessDate}`);
const premiere = result('premiere', [
  show('premiere:5.1', '2026-11-15', '11:00'),
  show('premiere:5.1', '2026-11-15', '13:30', 'premiere:nile-cinema'),
]);

test("a branch Premiere's site lists shows only Premiere's shows", async () => {
  const elcinema = result('elcinema', [
    show('elcinema:1', '2026-11-15', '12:00'), // Premiere has it at 11:00
    show('elcinema:1', '2026-11-19', '12:00'), // a day Premiere hasn't put on sale
    show('elcinema:2', '2026-11-15', '12:00'), // a film Premiere doesn't list there
    show('elcinema:1', '2026-11-15', '12:00', 'elcinema:sun-city'), // another cinema
  ]);
  const booking = result('elcinema-presales', [show('elcinema:1', '2026-11-16', '12:30')]);
  const results = [elcinema, booking, premiere];
  assert.deepEqual([...(await ownSiteCinemas(results, null))], [p90]);
  assert.equal(leaveToOwnSites(results, await ownSiteCinemas(results, null)), 4);
  assert.deepEqual(left(elcinema), ['elcinema:sun-city 2026-11-15']);
  assert.deepEqual(left(booking), []);
  assert.equal(premiere.showtimes.length, 2);
});

test('without Premiere in the run or a database, elCinema keeps everything', async () => {
  const elcinema = result('elcinema', [show('elcinema:1', '2026-11-15', '12:00')]);
  assert.equal(leaveToOwnSites([elcinema], await ownSiteCinemas([elcinema], null)), 0);
  assert.equal(elcinema.showtimes.length, 1);
});

test("VOX's cinemas likewise show only VOX's own shows", async () => {
  const almaza = 'elcinema:city-centre-almaza';
  const elcinema = result('elcinema', [
    show('elcinema:1', '2026-11-19', '12:00', almaza), // a day VOX hasn't put on sale
    show('elcinema:1', '2026-11-15', '12:00', 'elcinema:sun-city'),
  ]);
  const vox = result('vox', [show('vox:hadoota-arabic', '2026-11-15', '11:00', almaza)]);
  const results = [elcinema, vox];
  assert.equal(leaveToOwnSites(results, await ownSiteCinemas(results, null)), 1);
  assert.deepEqual(left(elcinema), ['elcinema:sun-city 2026-11-15']);
});

test("the chain's shows take elCinema's price for the same film, time and hall type", () => {
  const at = (filmId: string, time: string, format: string, priceEgp?: number, cinemaId = p90): Showtime => ({
    ...show(filmId, '2026-11-15', time, cinemaId), format, priceEgp,
  });
  const elcinema = result('elcinema', [
    at('elcinema:1', '11:00', 'Standard', 160), // matinee
    at('elcinema:1', '14:00', 'Standard', 200),
    at('elcinema:1', '14:00', 'MX4D · 4DX', 275),
    at('elcinema:1', '20:00', 'Standard', 200, 'elcinema:sun-city'), // another cinema
  ]);
  const own = result('premiere', [
    at('premiere:5.1', '11:00', 'Standard'), // 160: same time
    at('premiere:5.1', '12:00', 'Standard'), // 160: nearest that day, within 90 minutes
    at('premiere:5.1', '14:00', 'MX4D'), // 275: the MX4D hall, not the 200 Standard one
    at('premiere:5.1', '17:00', 'Standard'), // none: nothing within 90 minutes
    at('premiere:5.1', '20:00', 'Standard'), // none: only another cinema's
    at('premiere:5.1', '14:00', 'Luxe'), // none: hall types differ and prices disagree
    at('premiere:9', '11:00', 'Standard'), // none: another film
  ]);
  const filmToMovie = { 'elcinema:1': 'm1', 'premiere:5.1': 'm1', 'premiere:9': 'm9' };
  assert.equal(borrowPrices([elcinema, own], filmToMovie), 3);
  assert.deepEqual(own.showtimes.map((s) => s.priceEgp ?? null), [160, 160, 275, null, null, null, null]);
});

test('elCinema read on its own prices the stored chain shows in the database', async () => {
  const stored: Record<string, Record<string, unknown>[]> = {
    premiere: [
      { id: 'a', cinema_id: p90, movie_id: 'm1', business_date: '2026-11-15', starts_at: '2026-11-15T09:00:00+00:00', format: 'Standard' },
      { id: 'b', cinema_id: p90, movie_id: 'm9', business_date: '2026-11-15', starts_at: '2026-11-15T09:00:00+00:00', format: 'Standard' },
    ],
    vox: [],
  };
  const updates: [number, string[]][] = [];
  // Just the calls borrowPricesFromDb makes.
  const db = {
    from: () => {
      let source = '';
      const q = {
        select: () => q, like: () => q, is: () => q, gt: () => q, order: () => q,
        eq: (_: string, v: string) => ((source = v), q),
        range: async () => ({ data: stored[source], error: null }),
        update: (v: { price_egp: number }) => ({ in: async (_: string, ids: string[]) => (updates.push([v.price_egp, ids]), { error: null }) }),
      };
      return q;
    },
  } as never;
  const elcinema = result('elcinema', [{ ...show('elcinema:1', '2026-11-15', '11:00'), priceEgp: 160 }]);
  assert.equal(await borrowPricesFromDb(db, [elcinema], { 'elcinema:1': 'm1' }), 1);
  assert.deepEqual(updates, [[160, ['a']]]);
  // with the chain's own site in the run, its shows are priced there instead
  assert.equal(await borrowPricesFromDb(db, [elcinema, result('premiere', []), result('vox', [])], {}), 0);
});
