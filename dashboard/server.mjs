// عالشباك — local stats dashboard. Reads the app's Supabase tables with the
// service-role key from scraper/.env and serves one page on this computer
// only (127.0.0.1). The key never reaches the browser: the page asks this
// server for /api/stats, which does the counting.
//
//   node dashboard/server.mjs          then open http://127.0.0.1:4545
//   PORT=5000 node dashboard/server.mjs
//
// Egress matters on the free plan, so the notification log (tens of thousands
// of rows) is never downloaded: its numbers come from count-only requests,
// and only the newest few hundred sent rows are read for the "latest" list.
// Results are cached for five minutes; the page's Refresh button skips it.

import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
try { process.loadEnvFile(join(here, '..', 'scraper', '.env')); } catch { /* use the environment */ }

const URL_ = process.env.SUPABASE_URL;
const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!URL_ || !KEY) {
  console.error('Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY (scraper/.env).');
  process.exit(1);
}
const PORT = Number(process.env.PORT) || 4545;
const HEADERS = { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Accept-Profile': 'shebbak' };

// ---------- Supabase REST ----------

async function rows(path) {
  const out = [];
  for (let from = 0; ; from += 1000) {
    const res = await fetch(`${URL_}/rest/v1/${path}`, {
      headers: { ...HEADERS, Range: `${from}-${from + 999}`, 'Range-Unit': 'items' },
    });
    if (!res.ok) throw new Error(`${path.split('?')[0]}: ${res.status} ${await res.text()}`);
    const page = await res.json();
    out.push(...page);
    if (page.length < 1000) return out;
  }
}

async function count(path) {
  const res = await fetch(`${URL_}/rest/v1/${path}${path.includes('?') ? '&' : '?'}select=*`, {
    method: 'HEAD',
    headers: { ...HEADERS, Prefer: 'count=exact', Range: '0-0', 'Range-Unit': 'items' },
  });
  if (!res.ok && res.status !== 206) throw new Error(`${path}: ${res.status}`);
  return Number((res.headers.get('content-range') ?? '*/0').split('/')[1]) || 0;
}

// ---------- dates (Cairo days) ----------

const cairoDay = (d = new Date()) =>
  new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(d);
const addDays = (day, n) => {
  const t = new Date(`${day}T12:00:00Z`);
  t.setUTCDate(t.getUTCDate() + n);
  return t.toISOString().slice(0, 10);
};
const dayList = (from, to) => {
  const out = [];
  for (let d = from; d <= to; d = addDays(d, 1)) out.push(d);
  return out;
};
// The UTC instant a Cairo day starts (Egypt is UTC+2 or +3 in summer).
const cairoStart = (day) => {
  const guess = new Date(`${day}T00:00:00+02:00`);
  const offset = Number(new Intl.DateTimeFormat('en', { timeZone: 'Africa/Cairo', timeZoneName: 'shortOffset' })
    .formatToParts(guess).find((p) => p.type === 'timeZoneName').value.replace('GMT', '') || 0);
  return new Date(`${day}T00:00:00${offset >= 0 ? '+' : '-'}${String(Math.abs(offset)).padStart(2, '0')}:00`).toISOString();
};

const tally = (list, key) => {
  const m = new Map();
  for (const x of list) { const k = key(x); if (k != null) m.set(k, (m.get(k) ?? 0) + 1); }
  return m;
};
const top = (map, n) => [...map].sort((a, b) => b[1] - a[1]).slice(0, n);
const versionKey = (v) => (v ?? '0').split(/[.+-]/).map((x) => String(Number(x) || 0).padStart(4, '0')).join('.');

// ---------- the numbers ----------

const KINDS = ['digest', 'days', 'shows', 'opened'];
const OUTCOMES = ['sent', 'daily_limit', 'other_cinemas', 'not_new', 'nobody_follows', 'stale_device', 'failed', 'no_firebase'];
const LOG_KEEP_DAYS = 14;

async function stats(range) {
  const today = cairoDay();
  const [opens, devices, backups, cinemas, movies, retention, feedback] = await Promise.all([
    rows('app_opens?select=install_id,day,platform,version&order=day'),
    rows('devices?select=platform,following,cinemas,created_at'),
    rows('settings_backups?select=settings,platform,updated_at'),
    rows('cinemas?select=id,name,name_ar,city,chain'),
    rows('movies?select=id,title,title_ar'),
    rows('retention?select=*&limit=12'),
    rows('feedback?select=id,created_at,kind,message,contact,platform,version,handled&order=created_at.desc'),
  ]);

  // Users and installs, from the one-per-day open report.
  const first = new Map();
  for (const o of opens) if (!first.has(o.install_id)) first.set(o.install_id, o);
  const trackedSince = opens[0]?.day ?? today;
  const span = range === 'all' ? null : Number(range);
  const from = span ? addDays(today, -(span - 1)) : trackedSince;
  const days = dayList(from < trackedSince ? trackedSince : from, today);
  const byDay = new Map(days.map((d) => [d, { day: d, users: 0, android: 0, ios: 0, installs: 0 }]));
  for (const o of opens) {
    const b = byDay.get(o.day);
    if (b) { b.users++; if (o.platform === 'ios') b.ios++; else if (o.platform === 'android') b.android++; }
  }
  for (const f of first.values()) { const b = byDay.get(f.day); if (b) b.installs++; }

  const activeSince = (fromDay) => new Set(opens.filter((o) => o.day >= fromDay).map((o) => o.install_id)).size;
  const installsBetween = (a, b) => [...first.values()].filter((f) => f.day >= a && f.day <= b).length;
  const len = days.length;
  const prevFrom = addDays(days[0], -len), prevTo = addDays(days[0], -1);
  const opensOn = (d) => opens.filter((o) => o.day === d).length;

  // Which version each phone that opened the app in the last 7 days runs.
  const recent = new Map();
  for (const o of opens) if (o.day >= addDays(today, -6)) recent.set(o.install_id, o);
  const versions = top(tally([...recent.values()], (o) => `${o.platform} ${o.version ?? '?'}`), 99)
    .map(([name, n]) => ({ name, n, platform: name.split(' ')[0] }))
    .sort((a, b) => a.platform.localeCompare(b.platform) || versionKey(b.name.split(' ')[1]).localeCompare(versionKey(a.name.split(' ')[1])));

  // Phones registered for notifications.
  const cinemaName = new Map(cinemas.map((c) => [c.id, c.name]));
  const cinemaCity = new Map(cinemas.map((c) => [c.id, c.city]));
  const movieName = new Map(movies.map((m) => [m.id, m.title]));
  const devicePlatforms = Object.fromEntries(tally(devices, (d) => d.platform));
  // `following` also carries the app's markers (push.dart): '*' every film at
  // my cinemas, '@all-cinemas', '@no-weekly', and '@play' for Play installs.
  const isFilm = (id) => !id.startsWith('@') && id !== '*';
  const films = (d) => d.following.filter(isFilm);
  const has = (m) => devices.filter((d) => d.following.includes(m)).length;
  const android = devices.filter((d) => d.platform === 'android');
  const following = devices.filter((d) => films(d).length).length;
  const topCinemas = top(tally(devices.flatMap((d) => d.cinemas), (c) => c), 10);
  const topFilms = top(tally(devices.flatMap(films), (c) => c), 10);
  const cities = top(tally(devices.flatMap((d) => [...new Set(d.cinemas.map((c) => cinemaCity.get(c)).filter(Boolean))]), (c) => c), 8);
  const newDevices = devices.filter((d) => cairoDay(new Date(d.created_at)) >= days[0]).length;
  const avg = (xs) => (xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : 0);

  // Settings people chose (backed up so they survive a reinstall).
  const s = backups.map((b) => b.settings ?? {});
  const share = (f) => ({ n: s.filter(f).length, of: s.length });
  const appearance = Object.fromEntries(tally(s, (x) => x.appearance ?? 'system'));
  const homeCities = top(tally(s, (x) => x.homeCity || null), 6);

  // Notifications: counts only, never the rows.
  const logFrom = days[0] < addDays(today, -(LOG_KEEP_DAYS - 1)) ? addDays(today, -(LOG_KEEP_DAYS - 1)) : days[0];
  const since = cairoStart(logFrom);
  const q = (extra) => `notification_log?run_at=gte.${encodeURIComponent(since)}${extra}`;
  const [outcomeCounts, kindCounts, logDays, latestRows, failures, lastRun] = await Promise.all([
    Promise.all(OUTCOMES.map((o) => count(q(`&outcome=eq.${o}`)))),
    Promise.all(KINDS.map((k) => count(q(`&outcome=eq.sent&kind=eq.${k}`)))),
    Promise.all(dayList(logFrom, today).map(async (d) => ({
      day: d,
      sent: await count(`notification_log?outcome=eq.sent&run_at=gte.${encodeURIComponent(cairoStart(d))}&run_at=lt.${encodeURIComponent(cairoStart(addDays(d, 1)))}`),
    }))),
    rows('notification_log?select=run_at,kind,film,movie_id,title,body,cinemas&outcome=eq.sent&order=run_at.desc,id.desc&limit=600'),
    rows(`notification_log?select=run_at,film,error,outcome&outcome=in.(failed,no_firebase)&run_at=gte.${encodeURIComponent(since)}&order=run_at.desc&limit=20`),
    rows('notification_log?select=run_at&order=run_at.desc&limit=1'),
  ]);
  const outcomes = Object.fromEntries(OUTCOMES.map((o, i) => [o, outcomeCounts[i]]));
  const kinds = Object.fromEntries(KINDS.map((k, i) => [k, kindCounts[i]]));
  kinds.other = Math.max(0, outcomes.sent - kindCounts.reduce((a, b) => a + b, 0));

  // One entry per message sent in a run, with how many phones got it.
  const groups = new Map();
  for (const r of latestRows) {
    const k = `${r.run_at}|${r.kind}|${r.title}|${r.body}`;
    const g = groups.get(k) ?? { at: r.run_at, kind: r.kind, film: r.film, title: r.title, body: r.body, phones: 0 };
    g.phones++;
    groups.set(k, g);
  }
  const filmFromLog = new Map(latestRows.map((r) => [r.movie_id, r.film]));

  const [moviesN, cinemasN, showtimesN, upcomingN] = await Promise.all([
    count('movies'), count('cinemas'), count('showtimes'), count(`showtimes?business_date=gte.${today}`),
  ]);

  return {
    generatedAt: new Date().toISOString(),
    today, range, from: days[0], trackedSince,
    users: {
      installs: first.size,
      installsInRange: installsBetween(days[0], today),
      installsPrev: installsBetween(prevFrom, prevTo),
      today: opensOn(today),
      yesterday: opensOn(addDays(today, -1)),
      active7: activeSince(addDays(today, -6)),
      active30: activeSince(addDays(today, -29)),
      activeRange: activeSince(days[0]),
      platforms: Object.fromEntries(tally([...first.values()], (f) => f.platform)),
      series: [...byDay.values()],
      versions,
      retention,
    },
    devices: {
      total: devices.length,
      newInRange: newDevices,
      platforms: devicePlatforms,
      following,
      avgFollowing: avg(devices.map((d) => films(d).length)),
      everyFilm: has('*'),
      allCinemas: has('@all-cinemas'),
      weeklyOff: has('@no-weekly'),
      androidPlay: android.filter((d) => d.following.includes('@play')).length,
      androidApk: android.filter((d) => !d.following.includes('@play')).length,
      avgCinemas: avg(devices.map((d) => d.cinemas.length)),
      topCinemas: topCinemas.map(([id, n]) => ({ id, name: cinemaName.get(id) ?? id, n })),
      topFilms: topFilms.map(([id, n]) => ({ id, name: movieName.get(id) ?? filmFromLog.get(id) ?? id, n })),
      cities: cities.map(([name, n]) => ({ name, n })),
    },
    settings: {
      backups: s.length,
      traits: [
        { name: 'Arabic interface', ...share((x) => x.english !== true) },
        { name: 'Alerts for every film at their cinemas', ...share((x) => x.everyFilm === true) },
        { name: 'Weekly roundup on', ...share((x) => x.weeklyRoundup === true) },
        { name: 'Alerts from all cinemas', ...share((x) => x.allCinemaAlerts === true) },
        { name: 'Home city set', ...share((x) => !!x.homeCity) },
        { name: 'Follow at least one film', ...share((x) => (x.following ?? []).length > 0) },
      ],
      appearance,
      homeCities: homeCities.map(([name, n]) => ({ name, n })),
    },
    notifications: {
      from: logFrom, keepDays: LOG_KEEP_DAYS, outcomes, kinds,
      perDay: logDays,
      latest: [...groups.values()].slice(0, 30),
      failures,
      lastRun: lastRun[0]?.run_at ?? null,
    },
    feedback,
    catalog: { movies: moviesN, cinemas: cinemasN, showtimes: showtimesN, upcoming: upcomingN },
  };
}

// ---------- server ----------

const cache = new Map();
const page = join(here, 'index.html');

createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  try {
    if (url.pathname === '/') {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
      return res.end(await readFile(page));
    }
    if (url.pathname === '/api/stats') {
      const range = ['7', '30', '90', 'all'].includes(url.searchParams.get('range')) ? url.searchParams.get('range') : '30';
      const hit = cache.get(range);
      if (!hit || url.searchParams.has('fresh') || Date.now() - hit.at > 5 * 60_000) {
        const started = Date.now();
        cache.set(range, { at: Date.now(), data: await stats(range) });
        console.log(`stats (${range}) in ${Date.now() - started} ms`);
      }
      res.writeHead(200, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
      return res.end(JSON.stringify(cache.get(range).data));
    }
    res.writeHead(404).end('Not found');
  } catch (e) {
    console.error(e);
    res.writeHead(500, { 'Content-Type': 'application/json' }).end(JSON.stringify({ error: String(e.message ?? e) }));
  }
}).listen(PORT, '127.0.0.1', () => console.log(`عالشباك stats → http://127.0.0.1:${PORT}`));
