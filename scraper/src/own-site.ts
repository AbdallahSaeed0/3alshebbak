// Cinemas shown from their chain's own site only: Premiere's branches
// (premiere.ts) and VOX's cinemas (vox.ts). Their times are the ones the chain
// sells, with a link to book each. elCinema lists these cinemas too (its
// theater pages and its booking page), but with shows the chain doesn't have:
// times moved, days missing, days not yet on sale filled in from the week
// before. So at a cinema the chain's own site lists, elCinema's shows are left
// out of a run and deleted from the database. If the chain's site fails for a
// while, the cinema keeps the shows its last good run stored.

import type { SupabaseClient } from '@supabase/supabase-js';
import type { ScrapeResult, SourceId } from './model.js';

/** Sources read from the chain's own site, which elCinema's copy steps back for. */
const OWN_SITES: SourceId[] = ['premiere', 'vox'];
/** elCinema's sources. */
const CEDING: SourceId[] = ['elcinema', 'elcinema-presales'];

/** The elCinema cinemas a chain's own site lists, from this run or (for a source not in it) the database. */
export async function ownSiteCinemas(results: ScrapeResult[], db: SupabaseClient | null): Promise<Set<string>> {
  const cinemas = new Set<string>();
  const ran = results.map((r) => r.source);
  for (const r of results) {
    if (!OWN_SITES.includes(r.source)) continue;
    for (const s of r.showtimes) if (s.cinemaId.startsWith('elcinema:')) cinemas.add(s.cinemaId);
  }
  const missing = OWN_SITES.filter((s) => !ran.includes(s));
  // Only needed to keep elCinema's copy out of a run that has it.
  if (!db || !missing.length || !results.some((r) => CEDING.includes(r.source))) return cinemas;
  for (const source of missing) {
    const { data, error } = await db
      .from('showtimes')
      .select('cinema_id')
      .eq('source', source)
      .like('cinema_id', 'elcinema:%')
      .gt('starts_at', new Date().toISOString())
      .limit(1000);
    if (error) throw new Error(`own-site cinemas (${source}): ${error.message}`);
    for (const r of data) cinemas.add(r.cinema_id as string);
  }
  return cinemas;
}

/** "MAX · Infinity Vision", "MAX VIP", "MAX" → "max": the hall type both copies agree on. */
const family = (format: string) => format.trim().split(/[\s·]+/)[0].toLowerCase();
/** How far apart elCinema's time and the chain's may be and still be the same show. */
const NEAR_MS = 90 * 60_000;

/**
 * The chain's own pages don't say what a ticket costs; elCinema's copy of the
 * same cinemas does. Before that copy is left out ([leaveToOwnSites]), each of
 * the chain's shows takes the price elCinema gives the same film at the same
 * cinema: at the same time, else the nearest time that day within 90 minutes
 * (prices go by time of day: matinees cost less). The hall type has to agree
 * where elCinema has more than one price to choose from. Returns how many
 * shows got a price.
 */
export function borrowPrices(results: ScrapeResult[], filmToMovie: Record<string, string>): number {
  const byDay = new Map<string, { at: number; format: string; price: number }[]>();
  for (const r of results) {
    if (!CEDING.includes(r.source)) continue;
    for (const s of r.showtimes) {
      const movie = filmToMovie[s.filmId];
      if (!movie || !s.priceEgp || s.priceEgp <= 0) continue;
      const key = `${s.cinemaId}|${movie}|${s.businessDate}`;
      let list = byDay.get(key);
      if (!list) byDay.set(key, (list = []));
      list.push({ at: Date.parse(s.start), format: s.format, price: s.priceEgp });
    }
  }
  if (!byDay.size) return 0;
  let priced = 0;
  for (const r of results) {
    if (!OWN_SITES.includes(r.source)) continue;
    for (const s of r.showtimes) {
      if (s.priceEgp) continue;
      const movie = filmToMovie[s.filmId];
      const listed = movie && byDay.get(`${s.cinemaId}|${movie}|${s.businessDate}`);
      if (!listed) continue;
      const at = Date.parse(s.start);
      const near = listed.filter((l) => Math.abs(l.at - at) <= NEAR_MS);
      const sameHall = near.filter((l) => family(l.format) === family(s.format));
      // Same hall type when elCinema has it; any hall type only at the very
      // same time and when every hall there costs the same.
      const pool = sameHall.length ? sameHall : near.filter((l) => l.at === at);
      if (!pool.length) continue;
      const closest = Math.min(...pool.map((l) => Math.abs(l.at - at)));
      const prices = new Set(pool.filter((l) => Math.abs(l.at - at) === closest).map((l) => l.price));
      if (prices.size !== 1) continue;
      s.priceEgp = [...prices][0];
      priced++;
    }
  }
  return priced;
}

/** Removes elCinema's shows at [cinemas]; returns how many. */
export function leaveToOwnSites(results: ScrapeResult[], cinemas: Set<string>): number {
  let removed = 0;
  for (const r of results) {
    if (!CEDING.includes(r.source) || !cinemas.size) continue;
    const before = r.showtimes.length;
    r.showtimes = r.showtimes.filter((s) => !cinemas.has(s.cinemaId));
    removed += before - r.showtimes.length;
  }
  return removed;
}

/**
 * Deletes elCinema's stored upcoming shows at [cinemas], for the sources this
 * run didn't have (a run with them leaves them out and deletes its own unseen
 * rows anyway); returns how many went.
 */
export async function removeCededFromDb(db: SupabaseClient, cinemas: Set<string>, ranSources: string[]): Promise<number> {
  const sources = CEDING.filter((s) => !ranSources.includes(s));
  if (!sources.length || !cinemas.size) return 0;
  const { error, count } = await db
    .from('showtimes')
    .delete({ count: 'exact' })
    .in('source', sources)
    .in('cinema_id', [...cinemas])
    .gt('starts_at', new Date().toISOString());
  if (error) throw new Error(`own-site cleanup: ${error.message}`);
  return count ?? 0;
}

/**
 * [borrowPrices] for a run that read elCinema without the chain's own site
 * (elCinema runs on its own, .github/workflows/elcinema.yml): the chain's
 * stored upcoming shows without a price take elCinema's from this run, and
 * are updated in the database. Returns how many got a price.
 */
export async function borrowPricesFromDb(
  db: SupabaseClient,
  results: ScrapeResult[],
  filmToMovie: Record<string, string>,
): Promise<number> {
  const ran = results.map((r) => r.source);
  const missing = OWN_SITES.filter((s) => !ran.includes(s));
  if (!missing.length || !results.some((r) => CEDING.includes(r.source))) return 0;
  const stored: ScrapeResult[] = [];
  const movies: Record<string, string> = { ...filmToMovie };
  const ids = new Map<object, string>();
  for (const source of missing) {
    const rows: { id: string; cinema_id: string; movie_id: string; business_date: string; starts_at: string; format: string }[] = [];
    for (let from = 0; ; from += 1000) {
      const { data, error } = await db
        .from('showtimes')
        .select('id,cinema_id,movie_id,business_date,starts_at,format')
        .eq('source', source)
        .like('cinema_id', 'elcinema:%')
        .is('price_egp', null)
        .gt('starts_at', new Date().toISOString())
        .order('id')
        .range(from, from + 999);
      if (error) throw new Error(`unpriced ${source} shows: ${error.message}`);
      rows.push(...(data ?? []));
      if (!data || data.length < 1000) break;
    }
    const showtimes = rows.map((r) => {
      movies[`db:${r.movie_id}`] = r.movie_id;
      const s = { cinemaId: r.cinema_id, filmId: `db:${r.movie_id}`, businessDate: r.business_date, start: r.starts_at, format: r.format };
      ids.set(s, r.id);
      return s;
    });
    stored.push({ source, showtimes } as unknown as ScrapeResult);
  }
  const priced = borrowPrices([...results.filter((r) => CEDING.includes(r.source)), ...stored], movies);
  if (!priced) return 0;
  const byPrice = new Map<number, string[]>();
  for (const r of stored) {
    for (const s of r.showtimes) {
      if (!s.priceEgp) continue;
      byPrice.set(s.priceEgp, [...(byPrice.get(s.priceEgp) ?? []), ids.get(s)!]);
    }
  }
  for (const [price, list] of byPrice) {
    for (let i = 0; i < list.length; i += 200) {
      const { error } = await db.from('showtimes').update({ price_egp: price }).in('id', list.slice(i, i + 200));
      if (error) throw new Error(`price stored shows: ${error.message}`);
    }
  }
  return priced;
}
