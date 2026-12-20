import assert from 'node:assert/strict';
import { test } from 'node:test';
import { movieRowGroups } from './supabase.js';
import { fold, mergeLocalDuplicates, stripVariants, usablePoster, type Movie } from './tmdb.js';

test('a title cut off at 24 characters, or tagged Arabic, is the film underneath', () => {
  assert.equal(stripVariants('Spider-Man: Brand New Da...'), 'Spider-Man: Brand New Da');
  assert.equal(stripVariants('The Hunger Games: Sunris…'), 'The Hunger Games: Sunris');
  assert.equal(stripVariants('Hexed Arabic'), 'Hexed');
  assert.equal(stripVariants('The Cat In The Hat -Arabic DUB'), 'The Cat In The Hat');
  assert.equal(stripVariants('Hexed (Arabic Dubbed)'), 'Hexed');
  // Scene's site since Dec 2026
  assert.equal(stripVariants('The Cat In The Hat - Arabic (dubbed)'), 'The Cat In The Hat');
  assert.equal(stripVariants('Spider-Man: Brand New Day - Extended Footage'), 'Spider-Man: Brand New Day');
  // Nothing to strip, and nothing left over to search for: kept as is.
  assert.equal(stripVariants('Clayface'), 'Clayface');
  assert.equal(stripVariants('Arabic'), 'Arabic');
  assert.equal(stripVariants('ليله باظت خالص'), 'ليله باظت خالص');
});

test('accents are ignored when comparing Latin titles', () => {
  assert.equal(fold('üç harfliler mühür'), 'uc harfliler muhur');
  assert.equal(fold('les misérables'), 'les miserables');
  assert.equal(fold('kıble'), 'kible');
});

test("a chain's stand-in for a missing poster is not a poster", () => {
  assert.equal(usablePoster('/_next/static/media/mif_logo.23a0b1cf.png'), null);
  assert.equal(usablePoster('https://premiere.example/_next/static/media/mif_logo.23a0b1cf.png'), null);
  assert.equal(usablePoster(undefined), null);
  assert.equal(usablePoster(null), null);
  assert.equal(
    usablePoster('https://mifcentral-api.premiere-cinemas.com/uploads/gallery/1794314747227-belkis.jpg'),
    'https://mifcentral-api.premiere-cinemas.com/uploads/gallery/1794314747227-belkis.jpg',
  );
  assert.equal(usablePoster('https://rnscinemas.com/image/6ae70be707e2127b110d86b3'), 'https://rnscinemas.com/image/6ae70be707e2127b110d86b3');
});

test("a run that saw a film at VOX only doesn't blank its poster, runtime or genres", () => {
  const withEverything = { id: 'local:a', title: 'A', fallback_poster_url: 'https://x/a.jpg', runtime: 100, title_ar: null, genres: ['Drama'] };
  const voxOnly = { id: 'local:b', title: 'B', fallback_poster_url: null, runtime: null, title_ar: null, genres: [] };
  const groups = movieRowGroups([withEverything, voxOnly]);
  assert.equal(groups.length, 2);
  const [first, second] = groups;
  // Whole row when everything is known (title_ar stays out: it's empty).
  assert.deepEqual(first, [{ id: 'local:a', title: 'A', fallback_poster_url: 'https://x/a.jpg', runtime: 100, genres: ['Drama'] }]);
  // Only the id and title when nothing else is: the stored poster stays.
  assert.deepEqual(second, [{ id: 'local:b', title: 'B' }]);
  for (const g of groups) for (const row of g) assert.equal('fallback_poster_url' in row && row.fallback_poster_url == null, false);
});

test('rows missing the same columns are saved together', () => {
  const rows = [1, 2, 3].map((n) => ({ id: `local:${n}`, fallback_poster_url: null, runtime: null, title_ar: null, genres: [] as string[] }));
  assert.equal(movieRowGroups(rows).length, 1);
  assert.equal(movieRowGroups(rows)[0].length, 3);
});

test('a film under another spelling, or as an event screening, is the TMDB film', () => {
  const mk = (id: string, title: string, tmdbId: number | null, titleAr: string | null = null) =>
    ({ id, tmdbId, title, titleAr, originalTitle: null }) as unknown as Movie;
  const movies = new Map<string, Movie>([
    ['tmdb:1', mk('tmdb:1', "Traveler's Hell", 1, 'جحيم العابرين')],
    ['tmdb:2', mk('tmdb:2', 'Spider-Man: Brand New Day', 2)],
    ['tmdb:3', mk('tmdb:3', 'Avatar', 3)],
    ['local:a', mk('local:a', "Traveller's Hell", null)],
    ['local:b', mk('local:b', 'Spider-Man: Brand New Day - Extended Footage', null)],
    ['local:c', mk('local:c', 'Avatar Fire and Ash', null)],
  ]);
  const map: Record<string, string> = { f1: 'local:a', f2: 'local:b', f3: 'local:c' };
  mergeLocalDuplicates(movies, map);
  assert.deepEqual(map, { f1: 'tmdb:1', f2: 'tmdb:2', f3: 'local:c' });
  assert.deepEqual([...movies.keys()].sort(), ['local:c', 'tmdb:1', 'tmdb:2', 'tmdb:3']);
});
