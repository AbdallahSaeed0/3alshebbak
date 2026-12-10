// Joins every source's films into one catalog of movies, matched to TMDB.
// The same film is listed by up to five chains under slightly different titles
// ("Avengers: Doomsday (2D)", "AVENGERS DOOMSDAY IMAX"…); a TMDB id is what
// makes them one movie in the app.
//
// Lookups are cached in data/tmdb-cache.json, so a normal run only asks TMDB
// about films it hasn't seen this week. data/tmdb-overrides.json pins a title
// to an id (or to null: "not on TMDB") when the automatic match gets it wrong —
// typically Egyptian films listed under a transliterated title.

import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { errorMessage, fetchText, pool, sleep } from './http.js';
import type { Film } from './model.js';

const API = 'https://api.themoviedb.org/3';
const CACHE_FILE = 'data/tmdb-cache.json';
const OVERRIDES_FILE = 'data/tmdb-overrides.json';
const HIT_TTL_MS = 7 * 24 * 3600_000;
const MISS_TTL_MS = 24 * 3600_000;
/** A person's IMDb id never changes; one with none yet may get one. */
const IMDB_HIT_TTL_MS = 365 * 24 * 3600_000;
const IMDB_MISS_TTL_MS = 30 * 24 * 3600_000;
/** IMDb, Rotten Tomatoes and Metacritic scores move: read them again daily. */
const OMDB_HIT_TTL_MS = 24 * 3600_000;
/** OMDb with no score for a film yet (not out): ask again in a few days. */
const OMDB_MISS_TTL_MS = 3 * 24 * 3600_000;
const MIN_SCORE = 0.75;

export interface Movie {
  /** `tmdb:<id>`, or `local:<normalized title>` for a film TMDB doesn't know. */
  id: string;
  tmdbId: number | null;
  title: string;
  titleAr: string | null;
  originalTitle: string | null;
  overview: string | null;
  posterPath: string | null;
  backdropPath: string | null;
  releaseDate: string | null;
  runtime: number | null;
  genres: string[];
  /** TMDB's vote average out of 10, once enough people voted. */
  rating: number | null;
  /** IMDb, Rotten Tomatoes and Metacritic scores, from OMDb. */
  ratings: Ratings | null;
  /** YouTube id of the trailer. */
  trailerKey: string | null;
  /** A chain's own poster, for films with no TMDB match. */
  fallbackPosterUrl: string | null;
  /** Who's in it and who directed it. */
  credits: Credits | null;
}

/** Short keys, like Credits. Each score is left out when that site has none. */
export interface Ratings {
  /** The film's IMDb id ("tt1160419"), for a link to its page. */
  i: string;
  /** IMDb rating out of 10, and how many voted. */
  imdb?: number;
  votes?: number;
  /** Rotten Tomatoes critics' score, percent. */
  rt?: number;
  /** Metacritic score out of 100. */
  mc?: number;
}

/** OMDb's answer for one film, as far as the scores go. */
interface OmdbFilm {
  Response?: string;
  Error?: string;
  imdbID?: string;
  imdbRating?: string;
  imdbVotes?: string;
  Ratings?: { Source: string; Value: string }[];
}

/** The scores in an OMDb answer, or null when it has none. */
export function parseOmdb(json: OmdbFilm): Ratings | null {
  if (json.Response !== 'True' || !json.imdbID) return null;
  const num = (v: string | undefined) => {
    const n = Number((v ?? '').replace(/,/g, ''));
    return v && v !== 'N/A' && Number.isFinite(n) ? n : undefined;
  };
  const source = (name: string) => json.Ratings?.find((r) => r.Source === name)?.Value;
  const r: Ratings = { i: json.imdbID };
  const imdb = num(json.imdbRating);
  const votes = num(json.imdbVotes) ?? 0;
  // Like TMDB's: a handful of votes says little.
  if (imdb && votes >= MIN_VOTES) {
    r.imdb = imdb;
    r.votes = votes;
  }
  const rt = num(source('Rotten Tomatoes')?.replace('%', ''));
  if (rt != null) r.rt = rt;
  const mc = num(source('Metacritic')?.split('/')[0]);
  if (mc != null) r.mc = mc;
  return r.imdb || r.rt != null || r.mc != null ? r : null;
}

/** Short keys: this goes into the catalog file every phone downloads. */
export interface Credits {
  /** Billed cast, top first: name, character, TMDB profile photo path, IMDb id ("nm0000138"). */
  cast: { n: string; c: string | null; p: string | null; i?: string | null }[];
  /** Directors' names. */
  dir: string[];
}

/** The billed cast the film page shows. */
const MAX_CAST = 15;

export interface Catalog {
  movies: Movie[];
  /** source film id → movie id */
  filmToMovie: Record<string, string>;
  unmatched: string[];
}

interface CacheEntry<T> { at: number; value: T }
type Cache = Record<string, CacheEntry<unknown>>;

interface TmdbSearchHit {
  id: number;
  title: string;
  original_title: string;
  release_date?: string;
  popularity: number;
}

interface TmdbDetails {
  id: number;
  title: string;
  original_title: string;
  original_language: string;
  overview: string;
  poster_path: string | null;
  backdrop_path: string | null;
  release_date: string;
  runtime: number | null;
  genres: { name: string }[];
  vote_average?: number;
  vote_count?: number;
  imdb_id?: string | null;
  videos?: { results: TmdbVideo[] };
}

interface TmdbCredits {
  cast: { id: number; name: string; character?: string; profile_path: string | null; order: number }[];
  crew: { name: string; job: string }[];
}

interface TmdbVideo {
  key: string;
  site: string;
  type: string;
  official: boolean;
  iso_639_1: string | null;
}

/** Fewer votes than this and TMDB's average says little. */
const MIN_VOTES = 20;

/**
 * The trailer to show: a YouTube trailer (a teaser if there's none), official
 * first, in the film's own language when it's Arabic.
 */
function pickTrailer(videos: TmdbVideo[], arabic: boolean): string | null {
  const score = (v: TmdbVideo) =>
    (v.type === 'Trailer' ? 4 : 0) + (v.official ? 2 : 0) + (arabic && v.iso_639_1 === 'ar' ? 1 : 0);
  const best = videos
    .filter((v) => v.site === 'YouTube' && (v.type === 'Trailer' || v.type === 'Teaser'))
    .sort((a, b) => score(b) - score(a))[0];
  return best?.key ?? null;
}

// Format and edition noise chains add to titles. Only words that can't be part
// of a real title ("Mad Max" keeps its Max); tags in brackets go separately.
const NOISE = /\b(imax|4dx|mx4d|screenx|dbox|d-box|2d|3d|infinity vision|dubbed|re-?release)\b/gi;

/** A comparable form of a title: lower case, no format tags, no punctuation. */
export function normalizeTitle(title: string): string {
  return title
    .toLowerCase()
    .replace(/\([^)]*\)|\[[^\]]*\]/g, ' ')
    .replace(NOISE, ' ')
    .replace(/&/g, ' and ')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim()
    .replace(/\s+/g, ' ');
}

/**
 * The film behind a listing's title: elCinema's booking menu cuts long titles
 * at 24 characters and adds "..." ("Spider-Man: Brand New Da..."), and chains
 * file an Arabic-dubbed show as its own title ("Hexed Arabic", "The Cat In The
 * Hat -Arabic DUB"). TMDB knows the film by neither.
 */
export function stripVariants(title: string): string {
  const cut = title.replace(/\s*(\.{3}|\u2026)\s*$/, '');
  const untagged = cut
    .replace(/[\s\-\u2013\u2014:(]*\b(extended footage|special (screening|presentation)|sneak peek)\)?\s*$/i, '')
    .replace(/[\s\-\u2013\u2014(]*\barabic(\s+dub(bed)?)?\)?\s*$/i, '')
    .trim();
  return untagged.length >= 4 ? untagged : cut.trim();
}

/** Letters without their accents ("Üç Harfliler" → "uc harfliler"), to compare Latin titles loosely. */
export function fold(text: string): string {
  return text
    .normalize('NFD')
    .replace(/\p{M}+/gu, '')
    .replace(/\u0131/g, 'i')
    .replace(/\u00df/g, 'ss')
    .replace(/[\u00f8\u00d8]/g, 'o');
}

/**
 * A poster URL that can show a picture: absolute, and not the stand-in a chain
 * puts where it has no poster (Premiere's own logo, as a relative path).
 */
export function usablePoster(url: string | null | undefined): string | null {
  if (!url || !/^https?:\/\//i.test(url)) return null;
  return /mif_logo|placeholder|no[-_]?(image|poster)|default[-_]poster/i.test(url) ? null : url;
}

/** The title to search TMDB with: format tags removed, punctuation kept. */
function searchQuery(title: string): string {
  return title.replace(/\([^)]*\)|\[[^\]]*\]/g, ' ').replace(NOISE, ' ').replace(/\s+/g, ' ').replace(/[\s:,-]+$/, '').trim();
}

/** Whether two strings differ by at most one inserted, dropped or changed letter. */
function withinOneEdit(a: string, b: string): boolean {
  if (a === b) return true;
  if (Math.abs(a.length - b.length) > 1) return false;
  let i = 0;
  while (i < a.length && i < b.length && a[i] === b[i]) i++;
  if (a.length === b.length) return a.slice(i + 1) === b.slice(i + 1);
  const [long, short] = a.length > b.length ? [a, b] : [b, a];
  return long.slice(i + 1) === short.slice(i);
}

const EVENT_TAGS = /\s+(extended footage|special (screening|presentation)|sneak peek|preview)$/;

/**
 * A film TMDB didn't match on its own can still be one it matched under
 * another spelling ("Traveller's Hell" at VOX, "Traveler's Hell" everywhere
 * else) or an event screening of one ("... - Extended Footage"). Each such
 * film moves to the TMDB film it names, when exactly one does: the app must
 * list a film once.
 */
export function mergeLocalDuplicates(movies: Map<string, Movie>, filmToMovie: Record<string, string>): string[] {
  const key = (t: string | null | undefined) => (t ? fold(normalizeTitle(stripVariants(t))).replace(EVENT_TAGS, '') : '');
  const known = [...movies.values()].filter((m) => m.tmdbId != null);
  const merged: string[] = [];
  for (const local of [...movies.values()].filter((m) => m.tmdbId == null)) {
    const keys = [key(local.title), key(local.titleAr)].filter((k) => k.length >= 4);
    const hits = known.filter((t) =>
      [t.title, t.titleAr, t.originalTitle].some((n) => {
        const c = key(n);
        return c && keys.some((k) => c === k || (k.length >= 8 && withinOneEdit(c, k)));
      }),
    );
    if (hits.length !== 1) continue;
    for (const [film, id] of Object.entries(filmToMovie)) if (id === local.id) filmToMovie[film] = hits[0].id;
    movies.delete(local.id);
    merged.push(`${local.title} → ${hits[0].title}`);
  }
  return merged;
}

export function similarity(a: string, b: string): number {
  if (a === b) return 1;
  if (a && b && (a.startsWith(b) || b.startsWith(a))) return 0.8;
  const ta = new Set(a.split(' '));
  const tb = new Set(b.split(' '));
  const common = [...ta].filter((t) => tb.has(t)).length;
  return common / Math.max(ta.size, tb.size, 1);
}

/** Films in cinemas now came out recently or are about to. */
function recency(releaseDate: string | undefined): number {
  if (!releaseDate) return 0;
  const months = (Date.now() - Date.parse(releaseDate)) / (30 * 24 * 3600_000);
  if (months >= -6 && months <= 18) return 0.25;
  // Old films do come back (re-releases, classics nights), so this is a nudge, not a rule.
  return 0;
}

class Tmdb {
  private cache: Cache = {};
  private overrides: Record<string, number | null> = {};
  /** Why OMDb refused this run (daily limit, bad key): no more asking it. */
  omdbError: string | null = null;

  constructor(private auth: { key?: string; token?: string }) {}

  static fromEnv(): Tmdb | null {
    const key = process.env.TMDB_API_KEY;
    const token = process.env.TMDB_READ_TOKEN;
    return key || token ? new Tmdb({ key, token }) : null;
  }

  async load() {
    this.cache = await readJson(CACHE_FILE, {});
    this.overrides = await readJson(OVERRIDES_FILE, {});
  }

  async save() {
    await mkdir('data', { recursive: true });
    await writeFile(CACHE_FILE, JSON.stringify(this.cache));
  }

  override(normalized: string): number | null | undefined {
    return normalized in this.overrides ? this.overrides[normalized] : undefined;
  }

  private async get<T>(path: string, params: Record<string, string>): Promise<T> {
    const url = new URL(API + path);
    for (const [k, v] of Object.entries(params)) url.searchParams.set(k, v);
    if (this.auth.key && !this.auth.token) url.searchParams.set('api_key', this.auth.key);
    const res = await fetch(url, {
      headers: this.auth.token ? { Authorization: `Bearer ${this.auth.token}` } : {},
      signal: AbortSignal.timeout(15_000),
    });
    if (res.status === 429) {
      await new Promise((r) => setTimeout(r, 2000));
      return this.get(path, params);
    }
    if (!res.ok) throw new Error(`TMDB ${path}: HTTP ${res.status}`);
    return (await res.json()) as T;
  }

  private async cached<T>(
    key: string,
    fetcher: () => Promise<T>,
    isHit: (v: T) => boolean,
    ttl: { hit: number; miss: number } = { hit: HIT_TTL_MS, miss: MISS_TTL_MS },
  ): Promise<T> {
    const entry = this.cache[key] as CacheEntry<T> | undefined;
    if (entry && Date.now() - entry.at < (isHit(entry.value) ? ttl.hit : ttl.miss)) return entry.value;
    const value = await fetcher();
    this.cache[key] = { at: Date.now(), value };
    return value;
  }

  /** Best TMDB id for a title, or null when nothing scores high enough. */
  async search(title: string): Promise<number | null> {
    const film = stripVariants(title);
    const query = searchQuery(film);
    const want = fold(normalizeTitle(film));
    return this.cached(
      // search2: earlier misses for cut-off and tagged titles are not kept.
      `search2:${want}`,
      async () => {
        const { results } = await this.get<{ results: TmdbSearchHit[] }>('/search/movie', {
          query,
          include_adult: 'false',
          language: /\p{Script=Arabic}/u.test(query) ? 'ar-EG' : 'en-US',
        });
        let best: { id: number; score: number } | null = null;
        for (const hit of results.slice(0, 10)) {
          const sim = Math.max(
            similarity(want, fold(normalizeTitle(hit.title))),
            similarity(want, fold(normalizeTitle(hit.original_title))),
          );
          const score = sim + recency(hit.release_date) + Math.min(hit.popularity, 100) / 2000;
          if (sim >= 0.6 && (!best || score > best.score)) best = { id: hit.id, score };
        }
        return best && best.score >= MIN_SCORE ? best.id : null;
      },
      (v) => v != null,
    );
  }

  /**
   * A film's running time from its elCinema page ("90 minutes"), for films
   * TMDB has no runtime for yet — new Egyptian releases, mostly. Cached like
   * TMDB lookups, so each page is read about once a week.
   */
  /**
   * IMDb, Rotten Tomatoes and Metacritic scores for a film, from OMDb (free
   * key, 1,000 requests a day, CC BY-NC: credited in the app). Null without
   * OMDB_API_KEY, or when OMDb has no score for it yet.
   */
  async omdb(imdbId: string): Promise<Ratings | null> {
    const key = process.env.OMDB_API_KEY;
    if (!key || !/^tt\d+$/.test(imdbId)) return null;
    const entry = this.cache[`omdb:${imdbId}`] as CacheEntry<Ratings | null> | undefined;
    if (this.omdbError) return entry?.value ?? null;
    try {
      return await this.cached(
        `omdb:${imdbId}`,
        async () => {
          const url = `https://www.omdbapi.com/?apikey=${encodeURIComponent(key)}&i=${imdbId}`;
          const res = await fetch(url, { signal: AbortSignal.timeout(15_000) });
          const json = (await res.json().catch(() => ({}))) as OmdbFilm;
          // "Movie not found!" is an answer; a limit or key error is not.
          if (!res.ok || (json.Response === 'False' && !/not found/i.test(json.Error ?? ''))) {
            throw new Error(`OMDb: ${json.Error ?? `HTTP ${res.status}`}`);
          }
          return parseOmdb(json);
        },
        (v) => v != null,
        { hit: OMDB_HIT_TTL_MS, miss: OMDB_MISS_TTL_MS },
      );
    } catch (e) {
      this.omdbError = errorMessage(e);
      // A day-old score beats none.
      return entry?.value ?? null;
    }
  }

  async elcinemaRuntime(url: string): Promise<number | null> {
    return this.cached(
      `elcinema-runtime:${url}`,
      async () => {
        await sleep(1500); // elCinema's pages are its product: one at a time, slowly.
        const page = await fetchText(url, 1);
        const mins = Number(/(\d{2,3})\s*minutes/i.exec(page.replace(/<[^>]*>/g, ' '))?.[1]);
        return mins >= 30 && mins <= 300 ? mins : null;
      },
      (v) => v != null,
    );
  }

  /**
   * A VOX film's portrait poster, from its own page, for films TMDB doesn't
   * know and no other chain gave a poster for. VOX's showtimes page has only a
   * wide banner. One page per film, slowly, cached.
   */
  async voxPoster(url: string): Promise<string | null> {
    return this.cached(
      `vox-poster:${url}`,
      async () => {
        await sleep(1500);
        const page = await fetchText(url, 1);
        return /https:\/\/assets\.voxcinemas\.com\/posters\/[^"'\s)<>]+/.exec(page)?.[0] ?? null;
      },
      (v) => v != null,
    );
  }

  /** Who's in a film and who directed it; null when TMDB lists nobody. */
  async credits(id: number): Promise<Credits | null> {
    const raw = await this.cached(
      `credits:${id}`,
      () => this.get<TmdbCredits>(`/movie/${id}/credits`, { language: 'en-US' }),
      () => true,
    );
    const billed = [...raw.cast].sort((a, b) => a.order - b.order).slice(0, MAX_CAST);
    const cast = await Promise.all(
      billed.map(async (p) => ({
        n: p.name,
        c: p.character?.trim() || null,
        p: p.profile_path,
        // The app opens their IMDb page; a failed lookup just leaves it out.
        i: await this.imdbId(p.id).catch(() => null),
      })),
    );
    const dir = [...new Set(raw.crew.filter((p) => p.job === 'Director').map((p) => p.name))];
    return cast.length || dir.length ? { cast, dir } : null;
  }

  /** A person's IMDb id ("nm0000138"), asked about once a year. */
  async imdbId(personId: number | undefined): Promise<string | null> {
    if (!personId) return null;
    return this.cached(
      `person-imdb:${personId}`,
      async () => {
        const ids = await this.get<{ imdb_id: string | null }>(`/person/${personId}/external_ids`, {});
        return ids.imdb_id && /^nm\d+$/.test(ids.imdb_id) ? ids.imdb_id : null;
      },
      (v) => v != null,
      { hit: IMDB_HIT_TTL_MS, miss: IMDB_MISS_TTL_MS },
    );
  }

  async details(id: number): Promise<{ en: TmdbDetails; arTitle: string | null; trailerKey: string | null }> {
    const { en, ar } = await this.cached(
      // v2: with the rating and videos.
      `movie-en-ar-v2:${id}`,
      async () => ({
        en: await this.get<TmdbDetails>(`/movie/${id}`, {
          language: 'en-US',
          append_to_response: 'videos',
          include_video_language: 'ar,en,null',
        }),
        ar: await this.get<TmdbDetails>(`/movie/${id}`, { language: 'ar-EG' }),
      }),
      () => true,
    );
    // With no Arabic translation TMDB falls back to the original title — which
    // for a Kurdish or Persian film is in Arabic script but isn't Arabic.
    const untranslated = ar.title === ar.original_title && ar.original_language !== 'ar';
    const arTitle =
      ar.title && ar.title !== en.title && !untranslated && /\p{Script=Arabic}/u.test(ar.title) ? ar.title : null;
    const trailerKey = pickTrailer(en.videos?.results ?? [], en.original_language === 'ar');
    return { en, arTitle, trailerKey };
  }
}

async function readJson<T>(path: string, fallback: T): Promise<T> {
  try {
    return JSON.parse(await readFile(path, 'utf8')) as T;
  } catch {
    return fallback;
  }
}

/**
 * A film TMDB doesn't know. Built from every chain's listing of it, not the
 * first one: VOX and Scene give no poster, runtime or genres, and whichever
 * chain happened to come first used to decide what the film had.
 */
function localMovie(normalized: string, group: Film[]): Movie {
  const film = group[0];
  const named = group.find((f) => /\p{Script=Arabic}/u.test(f.title));
  const genres = group.find((f) => f.genres)?.genres;
  return {
    id: `local:${normalized.replace(/ /g, '-') || createHash('sha1').update(film.id).digest('hex').slice(0, 12)}`,
    tmdbId: null,
    title: searchQuery(film.title) || film.title,
    titleAr: named ? named.title : null,
    originalTitle: null,
    overview: null,
    posterPath: null,
    backdropPath: null,
    releaseDate: null,
    runtime: group.find((f) => f.durationMins)?.durationMins ?? null,
    genres: genres ? genres.split(/\s*[,|]\s*/).filter(Boolean) : [],
    rating: null,
    ratings: null,
    trailerKey: null,
    fallbackPosterUrl: group.map((f) => usablePoster(f.posterUrl)).find(Boolean) ?? null,
    credits: null,
  };
}

/**
 * Matches every source film to a movie. Without TMDB credentials, films are
 * still joined by normalized title so the rest of the pipeline works.
 */
export async function buildCatalog(films: Film[], log: (m: string) => void = () => {}): Promise<Catalog> {
  const tmdb = Tmdb.fromEnv();
  if (!tmdb) log('TMDB_API_KEY / TMDB_READ_TOKEN not set: joining films by title only');
  await tmdb?.load();

  // One lookup per distinct title, however many chains list it.
  const byTitle = new Map<string, Film[]>();
  for (const f of films) {
    const key = normalizeTitle(f.title);
    byTitle.set(key, [...(byTitle.get(key) ?? []), f]);
  }

  const movies = new Map<string, Movie>();
  const filmToMovie: Record<string, string> = {};
  const unmatched: string[] = [];

  await pool([...byTitle.entries()], 4, async ([normalized, group]) => {
    let tmdbId: number | null = null;
    if (tmdb) {
      try {
        const pinned = tmdb.override(normalized);
        tmdbId = pinned !== undefined ? pinned : await tmdb.search(group[0].title);
        if (tmdbId != null && !movies.has(`tmdb:${tmdbId}`)) {
          const { en, arTitle, trailerKey } = await tmdb.details(tmdbId);
          // Credits are extra: a failed lookup leaves them out, not the film.
          const credits = await tmdb.credits(tmdbId).catch((e) => {
            log(`TMDB credits ${tmdbId}: ${errorMessage(e)}`);
            return null;
          });
          movies.set(`tmdb:${tmdbId}`, {
            id: `tmdb:${tmdbId}`,
            tmdbId,
            title: en.title,
            titleAr: arTitle,
            originalTitle: en.original_title !== en.title ? en.original_title : null,
            overview: en.overview || null,
            posterPath: en.poster_path,
            backdropPath: en.backdrop_path,
            releaseDate: en.release_date || null,
            runtime: en.runtime || null,
            genres: en.genres.map((g) => g.name),
            rating: (en.vote_count ?? 0) >= MIN_VOTES && en.vote_average ? Math.round(en.vote_average * 10) / 10 : null,
            ratings: en.imdb_id ? await tmdb.omdb(en.imdb_id) : null,
            trailerKey,
            fallbackPosterUrl: group.map((f) => usablePoster(f.posterUrl)).find(Boolean) ?? null,
            credits,
          });
        }
      } catch (e) {
        log(`TMDB "${group[0].title}": ${errorMessage(e)}`);
        tmdbId = null;
      }
    }
    let movieId: string;
    if (tmdbId != null && movies.has(`tmdb:${tmdbId}`)) {
      movieId = `tmdb:${tmdbId}`;
    } else {
      const local = localMovie(normalized, group);
      movieId = local.id;
      if (!movies.has(movieId)) movies.set(movieId, local);
      unmatched.push(group[0].title);
    }
    for (const f of group) filmToMovie[f.id] = movieId;
  });

  if (tmdb?.omdbError) log(`${tmdb.omdbError}: kept the scores already read`);
  for (const line of mergeLocalDuplicates(movies, filmToMovie)) log(`merged: ${line}`);

  // TMDB often has no runtime for a new local release; elCinema's page does.
  if (tmdb) {
    for (const movie of movies.values()) {
      if (movie.runtime) continue;
      const page = films.find((f) => filmToMovie[f.id] === movie.id && /elcinema\.com\/(en\/)?work\/\d+/.test(f.url ?? ''))?.url;
      if (!page) continue;
      try {
        movie.runtime = await tmdb.elcinemaRuntime(page);
      } catch (e) {
        log(`elCinema runtime "${movie.title}": ${errorMessage(e)}`);
      }
    }
  }

  // A film no chain gave a poster for but VOX lists: VOX's own page has one.
  if (tmdb) {
    for (const movie of movies.values()) {
      if (movie.posterPath || movie.fallbackPosterUrl) continue;
      const page = films.find(
        (f) => filmToMovie[f.id] === movie.id && /^https:\/\/egy\.voxcinemas\.com\/movies\/[^?#]+$/.test(f.url ?? ''),
      )?.url;
      if (!page) continue;
      try {
        movie.fallbackPosterUrl = await tmdb.voxPoster(page);
      } catch (e) {
        log(`VOX poster "${movie.title}": ${errorMessage(e)}`);
      }
    }
  }

  await tmdb?.save();
  return { movies: [...movies.values()], filmToMovie, unmatched: unmatched.sort() };
}
