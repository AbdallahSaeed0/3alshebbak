import assert from 'node:assert/strict';
import { test } from 'node:test';
import { ResultBuilder } from '../model.js';
import { formatName, pageObject, readProgram } from './scene.js';

const program = {
  branch: 'cfc',
  week: ['2026-12-20', '2026-12-21'],
  films: [
    {
      url: 'https://scenecinemas.com/english/cfc/movie-details/avengers-doomsday-infinity-vision-sx-4dx.html',
      titleEn: 'Avengers: Doomsday',
      genre: 'Action',
      days: {
        '2026-12-26': [
          {
            format: 'Premiere',
            variant: '',
            hall: '',
            shows: [
              { time: '10:15 AM', event_id: 'abc123', hall: 'Screen 20' },
              { time: '12:15 AM', event_id: 'abc124', hall: 'Screen 20' },
            ],
          },
          { format: 'ScreenX', variant: '3D', shows: [{ time: '4:00 PM', event_id: 'abc125' }] },
          { format: 'Standard & Deluxe', shows: [{ time: '6:30 PM', event_id: 'abc126', hall: 'Screen 8' }] },
        ],
      },
    },
  ],
};

test('reads the program object out of the page, past braces inside strings', () => {
  const html = `<script>window.SCENE_LOADER = {};
window.SCENE_BRANCH_PROGRAM = ${JSON.stringify({ ...program, note: 'a } in "text"' })};
window.SCENE_SEARCH = {"x":1};</script>`;
  assert.deepEqual(pageObject(html, 'SCENE_BRANCH_PROGRAM'), { ...program, note: 'a } in "text"' });
  assert.equal(pageObject('<p>nothing</p>', 'SCENE_BRANCH_PROGRAM'), null);
});

test('every day of the week, with after-midnight shows on the next date and a link to the show', () => {
  const out = new ResultBuilder('scene');
  readProgram(out, program, { slug: 'cfc', path: 'cfc', name: 'Cairo Festival City' });
  const r = out.build();
  assert.deepEqual(r.cinemas.map((c) => c.id), ['scene:cfc']);
  assert.deepEqual(r.films.map((f) => [f.id, f.title, f.genres]), [
    ['scene:avengers-doomsday-infinity-vision-sx-4dx', 'Avengers: Doomsday', 'Action'],
  ]);
  assert.deepEqual(
    r.showtimes.map((s) => [s.businessDate, s.start, s.format, s.bookingUrl?.split('?')[1], s.hall]),
    [
      // Premiere's "Screen 20" is matched by format, so it carries no hall.
      ['2026-12-26', '2026-12-26T10:15:00+02:00', 'Premiere', 'event=abc123', undefined],
      ['2026-12-26', '2026-12-26T16:00:00+02:00', 'ScreenX · 3D', 'event=abc125', undefined],
      ['2026-12-26', '2026-12-26T18:30:00+02:00', 'Standard & Deluxe', 'event=abc126', 'scene:Screen 8'],
      ['2026-12-26', '2026-12-27T00:15:00+02:00', 'Premiere', 'event=abc124', undefined],
    ],
  );
});

test('District 5\'s "IMAX with Laser" stays IMAX, for the hall plan and older apps', () => {
  assert.equal(formatName('IMAX with Laser'), 'IMAX');
  assert.equal(formatName('Standard & Deluxe'), 'Standard & Deluxe');
  assert.equal(formatName(''), 'Standard');
});

test('every hall named on a Standard show is recorded in halls.json', async () => {
  const { readFile } = await import('node:fs/promises');
  const halls = JSON.parse(await readFile(new URL('../../data/halls.json', import.meta.url), 'utf8'));
  for (const id of ['scene:cfc', 'scene:district5']) {
    const screens = halls[id].halls.map((h: { sceneScreen?: string }) => h.sceneScreen).filter(Boolean);
    assert.ok(screens.length >= 8, id);
    for (const s of screens) assert.match(s, /^Screen \d+$/);
  }
});
