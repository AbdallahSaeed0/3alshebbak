// Scene Cinemas: scenecinemas.com/english/<branch> (cfc, d5). Plain HTML, no
// bot protection. Each branch's home page carries its whole week as JSON in
// `window.SCENE_BRANCH_PROGRAM = {…}`: every film, and per day its formats,
// each with its shows (time, hall, event id). One page per branch is enough.
// (Until Dec 2026 each branch had its own site, cfc.scenecinemas.com, with a
// page per film; those hosts now redirect here.)

import { clean, errorMessage, fetchText, slugOf } from '../http.js';
import { ResultBuilder, type Source } from '../model.js';
import { showStart } from '../time.js';

const ORIGIN = 'https://scenecinemas.com';

/** slug: the cinema's id from before the move (kept, the app and halls.json use it); path: its page now. */
const BRANCHES = [
  { slug: 'cfc', path: 'cfc', name: 'Cairo Festival City' },
  { slug: 'district5', path: 'd5', name: 'District 5' },
];

export interface SceneShow {
  time: string;
  event_id?: string;
  hall?: string;
}

export interface SceneProgram {
  branch?: string;
  week?: string[];
  films?: {
    slug?: string;
    url?: string;
    title?: string;
    titleEn?: string;
    genre?: string;
    days?: Record<string, { format?: string; variant?: string; shows?: SceneShow[] }[]>;
  }[];
}

/** The object literal assigned to `window.<name>` in the page, parsed. */
export function pageObject(html: string, name: string): unknown {
  const at = html.indexOf(`window.${name} =`);
  if (at < 0) return null;
  const start = html.indexOf('{', at);
  let depth = 0;
  let quote = '';
  for (let i = start; i < html.length; i++) {
    const c = html[i];
    if (quote) {
      if (c === '\\') i++;
      else if (c === quote) quote = '';
    } else if (c === '"' || c === "'") quote = c;
    else if (c === '{') depth++;
    else if (c === '}' && --depth === 0) return JSON.parse(html.slice(start, i + 1));
  }
  return null;
}

/**
 * The show's hall for the app's seat view ("scene:Screen 7", data/halls.json
 * sceneScreen), for Standard shows only. IMAX, 4DX, ScreenX and Premiere
 * halls are matched by format, and an app from before sceneScreen (1.0.5)
 * finds no hall at all for a show whose hall it doesn't know.
 */
export function hallOf(format: string, hall: string | undefined): string | undefined {
  const name = clean(hall);
  return /^Standard\b/i.test(format) && /^Screen \d+$/i.test(name) ? `scene:${name}` : undefined;
}

/**
 * The format as Scene names it, but "IMAX with Laser" (District 5, since Dec
 * 2026) stays "IMAX": the app matches halls by whole format parts, and the
 * hall plans (data/halls.json) and older apps know it as IMAX.
 */
export function formatName(format: string | undefined): string {
  return clean(format).replace(/^IMAX with Laser$/i, 'IMAX') || 'Standard';
}

/** One branch's week into [out]. */
export function readProgram(out: ResultBuilder, program: SceneProgram, branch: (typeof BRANCHES)[number]) {
  const page = `${ORIGIN}/english/${branch.path}`;
  const cinemaId = out.cinema({ slug: branch.slug, chain: 'Scene', name: branch.name, url: page });
  for (const film of program.films ?? []) {
    if (!film.url) continue;
    const url = new URL(film.url, ORIGIN).href.split('?')[0];
    const filmId = out.film({
      slug: slugOf(url),
      title: clean(film.titleEn || film.title),
      genres: clean(film.genre) || undefined,
      url,
    });
    for (const [businessDate, showings] of Object.entries(film.days ?? {})) {
      if (!/^\d{4}-\d{2}-\d{2}$/.test(businessDate)) continue;
      for (const showing of showings) {
        const format = [formatName(showing.format), clean(showing.variant)].filter(Boolean).join(' · ');
        for (const show of showing.shows ?? []) {
          const start = showStart(businessDate, show.time);
          if (!start) continue;
          // The film's page opens the booking at this show when given its event id.
          const bookingUrl = show.event_id ? `${url}?event=${encodeURIComponent(show.event_id)}` : undefined;
          out.showtime({ cinemaId, filmId, businessDate, start, format, bookingUrl, hall: hallOf(format, show.hall) });
        }
      }
    }
  }
}

export const scene: Source = {
  id: 'scene',
  async scrape() {
    const out = new ResultBuilder('scene');
    for (const branch of BRANCHES) {
      try {
        const program = pageObject(await fetchText(`${ORIGIN}/english/${branch.path}`), 'SCENE_BRANCH_PROGRAM') as SceneProgram | null;
        if (!program?.films?.length) {
          out.warn(`scene ${branch.path}: no SCENE_BRANCH_PROGRAM films on the page (layout changed?)`);
          continue;
        }
        readProgram(out, program, branch);
      } catch (e) {
        out.warn(`scene ${branch.path}: ${errorMessage(e)}`);
      }
    }

    const result = out.build();
    if (!result.showtimes.length) throw new Error('Site layout changed: Scene pages loaded but no showtimes were read');
    return result;
  },
};
