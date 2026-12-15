import assert from 'node:assert/strict';
import { test } from 'node:test';
import { hallName } from '../http.js';
import { splitTitle } from './vox.js';

test('an Infinity Vision listing is the same film in another format', () => {
  assert.deepEqual(splitTitle('Avengers: Doomsday (Infinity Vision)'), {
    title: 'Avengers: Doomsday',
    experience: 'Infinity Vision',
  });
  assert.deepEqual(splitTitle('Avengers: Doomsday'), { title: 'Avengers: Doomsday' });
});

test('hall names read like elCinema writes them', () => {
  assert.equal(hallName('GOLD'), 'Gold');
  assert.equal(hallName('PREMIUM'), 'Premium');
  assert.equal(hallName('IMAX'), 'IMAX');
  assert.equal(hallName('MAX VIP'), 'MAX VIP');
  assert.equal(hallName('MX4D'), 'MX4D');
  assert.equal(hallName(''), 'Standard');
});

test('Premiere formats read like elCinema writes them', async () => {
  const { premiereFormat } = await import('./premiere.js');
  assert.equal(premiereFormat('2D · PREMIUM'), 'Standard');
  assert.equal(premiereFormat('2D · MX4D'), 'MX4D');
  assert.equal(premiereFormat('2D · LUXE'), 'Luxe');
  assert.equal(premiereFormat('3D · IMAX'), '3D · IMAX');
});

test('a refusal is told apart from a passing fault', async () => {
  const { refused } = await import('./vox.js');
  assert.ok(refused('https://egy.voxcinemas.com/showtimes?c=x&d=1: HTTP 403'));
  assert.ok(refused('…: HTTP 429'));
  assert.ok(!refused('…: HTTP 500'));
  assert.ok(!refused('…: The operation was aborted due to timeout'));
});

// One film on VOX's furthest day, cut down: a bookable show is a link, one VOX
// lists but doesn't sell yet is a greyed span (Mall of Egypt, 23 Dec 2026).
const FAR_DAY = `
<article class="movie-compare" data-slug="avatar-fire-and-ash">
  <h2>Avatar: Fire and Ash</h2>
  <div class="dates">
    <h3>Mall of Egypt</h3>
    <ol class="showtimes">
      <li><strong>IMAX</strong>
        <ol>
          <li data-id="0021-12345"><a class="showtime" href="/booking/0021-12345">13:00</a></li>
          <li data-id="0021-12346"><span class="action showtime unavailable">20:30</span></li>
        </ol>
      </li>
    </ol>
  </div>
</article>`;

test('a show VOX lists without a booking link is not bookable', async () => {
  const cheerio = await import('cheerio');
  const { ResultBuilder } = await import('../model.js');
  const { parseCinemaDay } = await import('./vox.js');
  const out = new ResultBuilder('vox');
  parseCinemaDay(out, cheerio.load(FAR_DAY), '2026-12-23');
  const shows = out.build().showtimes;
  assert.deepEqual(
    shows.map((s) => [s.start, s.format, s.bookable]),
    [
      ['2026-12-23T13:00:00+02:00', 'IMAX', undefined],
      ['2026-12-23T20:30:00+02:00', 'IMAX', false],
    ],
  );
  assert.ok(shows.every((s) => s.cinemaId === 'elcinema:mall-of-egypt'));
});
