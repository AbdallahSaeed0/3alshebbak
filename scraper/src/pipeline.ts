// `npm run pipeline [-- renaissance scene …]` — scrape the named sources (all by
// default), then sync them. Sync runs even when a source failed: it uploads
// whichever of them is fresh in out/ and skips the rest.
// (A plain `a; b` npm script doesn't work on Windows, where npm uses cmd.exe.)

import { spawnSync } from 'node:child_process';

function step(script: string, args: string[] = []): number {
  const result = spawnSync(process.execPath, ['--import', 'tsx', script, ...args], { stdio: 'inherit' });
  return result.status ?? 1;
}

// run.ts's exit code when every site it was asked for failed. Each failure is
// kept in scrape_runs and there is nothing fresh to sync; the watchdog speaks
// up if a source stays stale, so this isn't a failed run (and no GitHub email).
const SITES_FAILED = 3;

const scraped = step('src/run.ts', process.argv.slice(2));
if (scraped === SITES_FAILED) {
  console.log('  every site failed this run: nothing to sync (failures are in scrape_runs)');
} else {
  const synced = step('src/sync.ts', process.argv.slice(2));
  process.exitCode = scraped || synced;
}
