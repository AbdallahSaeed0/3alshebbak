// `npm run sync [-- vox premiere …]` — takes the latest out/<source>.json files
// (only the named sources', when given), matches their films to TMDB and writes
// everything to Supabase. Without Supabase credentials it stops after matching
// and writes out/catalog.json instead (a dry run).

import { readdir, readFile, writeFile } from 'node:fs/promises';
import { errorMessage } from './http.js';
import { placeCinemas } from './locations.js';
import { borrowPrices, borrowPricesFromDb, leaveToOwnSites, ownSiteCinemas, removeCededFromDb } from './own-site.js';
import type { ScrapeResult } from './model.js';
import { notifyDrops } from './notify.js';
import { recordTraffic, supabaseFromEnv, trafficReport, upload } from './supabase.js';
import { publishSnapshot, recordSnapshot, snapshotDue } from './snapshot.js';
import { buildCatalog } from './tmdb.js';
import { weeklyRoundup } from './weekly.js';

/** Older scrape output is skipped: re-uploading it would mark stale shows as seen now. */
const MAX_AGE_MS = 2 * 3600_000;

async function freshResults(only: string[]): Promise<ScrapeResult[]> {
  const files = (await readdir('out')).filter(
    (f) => f.endsWith('.json') && f !== 'catalog.json' && (!only.length || only.includes(f.slice(0, -'.json'.length))),
  );
  const results: ScrapeResult[] = [];
  for (const file of files) {
    const r = JSON.parse(await readFile(`out/${file}`, 'utf8')) as ScrapeResult;
    if (Date.now() - Date.parse(r.fetchedAt) > MAX_AGE_MS) console.log(`  skip ${file}: scraped ${r.fetchedAt}, too old`);
    // Placed again here so a pin fixed by hand reaches Supabase on the next sync.
    else results.push(placeCinemas(r));
  }
  return results;
}

async function main() {
  try {
    process.loadEnvFile();
  } catch {
    // No .env: credentials may come from the real environment.
  }
  const runStartedAt = new Date().toISOString();
  const results = await freshResults(process.argv.slice(2));
  if (!results.length) throw new Error('Nothing fresh in out/ — run `npm run scrape` first');

  const films = results.flatMap((r) => r.films);
  const catalog = await buildCatalog(films, (m) => console.log(`  ${m}`));
  const matched = catalog.movies.filter((m) => m.tmdbId != null).length;
  console.log(
    `✓ catalog: ${films.length} chain listings → ${catalog.movies.length} movies ` +
      `(${matched} on TMDB, ${catalog.movies.length - matched} local)`,
  );
  if (catalog.unmatched.length) console.log(`  not on TMDB: ${catalog.unmatched.join(' · ')}`);

  // Always kept: it's what to check matches against, and what the app bundles offline.
  await writeFile('out/catalog.json', JSON.stringify(catalog, null, 2));
  const db = supabaseFromEnv();
  const ownSites = await ownSiteCinemas(results, db);
  // Before elCinema's copy goes: its prices, onto the chain's own shows.
  const borrowed = borrowPrices(results, catalog.filmToMovie);
  if (borrowed) console.log(`✓ prices: ${borrowed} of Premiere's and VOX's shows priced from elCinema`);
  // elCinema read on its own: the chain's stored shows, priced from this run.
  const storedPriced = db ? await borrowPricesFromDb(db, results, catalog.filmToMovie) : 0;
  if (storedPriced) console.log(`✓ prices: ${storedPriced} stored Premiere and VOX shows priced from elCinema`);
  const ceded = leaveToOwnSites(results, ownSites);
  if (ceded) console.log(`✓ own sites: ${ceded} of elCinema's shows left to Premiere's and VOX's own sites`);
  if (!db) {
    console.log('SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY not set: wrote out/catalog.json only (dry run)');
    return;
  }
  let removed = await upload(db, results, catalog, runStartedAt);
  if (results.some((r) => r.source === 'premiere' || r.source === 'vox')) {
    const gone = await removeCededFromDb(db, ownSites, results.map((r) => r.source));
    if (gone) console.log(`✓ own sites: ${gone} stored elCinema shows left to Premiere's and VOX's own sites`);
    removed += gone;
  }
  const showtimes = results.reduce((n, r) => n + r.showtimes.length, 0);
  console.log(`✓ supabase: ${results.map((r) => r.source).join(', ')} — ${showtimes} showtimes`);
  // SKIP_ALERTS=1: a run beside the main pipeline (elCinema's own workflow).
  // Its new shows are announced by the main pipeline's next run, which takes
  // every show first seen since its last check: two runs checking at once
  // could send the same alert twice.
  const alerts = process.env.SKIP_ALERTS !== '1';
  try {
    if (alerts) await notifyDrops(db, runStartedAt);
    else console.log('  notifications: left to the main pipeline (SKIP_ALERTS)');
  } finally {
    // After the alerts, so a tapped notification finds its shows in the file.
    await refreshSnapshot(db, removed);
  }
  if (alerts) await weeklyRoundup(db);
  await recordTraffic(db, runStartedAt, results.map((r) => r.source));
}

/**
 * Rebuilds the app's catalog file when something in it changed. Best effort:
 * without it the app reads the database directly, as before.
 */
async function refreshSnapshot(db: NonNullable<ReturnType<typeof supabaseFromEnv>>, removed: number) {
  try {
    const why = await snapshotDue(db, removed);
    if (!why) return console.log('  snapshot: nothing new, kept');
    const startedAt = new Date().toISOString();
    const bytes = await publishSnapshot(db);
    await recordSnapshot(db, startedAt, bytes);
    console.log(`✓ snapshot: ${(bytes / 1e6).toFixed(1)} MB (${why})`);
  } catch (e) {
    console.log(`  ! snapshot not published: ${errorMessage(e)}`);
  }
}

main()
  .catch((e) => {
    console.error(`✗ sync: ${errorMessage(e)}`);
    process.exitCode = 1;
  })
  .finally(() => console.log(`  supabase traffic: ${trafficReport()}`));
