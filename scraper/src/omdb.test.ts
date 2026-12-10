import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parseOmdb } from './tmdb.js';

test('reads IMDb, Rotten Tomatoes and Metacritic scores', () => {
  assert.deepEqual(
    parseOmdb({
      Response: 'True',
      imdbID: 'tt1160419',
      imdbRating: '8.0',
      imdbVotes: '1,094,313',
      Ratings: [
        { Source: 'Internet Movie Database', Value: '8.0/10' },
        { Source: 'Rotten Tomatoes', Value: '83%' },
        { Source: 'Metacritic', Value: '74/100' },
      ],
    }),
    { i: 'tt1160419', imdb: 8, votes: 1094313, rt: 83, mc: 74 },
  );
});

test('leaves out a site with no score', () => {
  assert.deepEqual(
    parseOmdb({ Response: 'True', imdbID: 'tt1', imdbRating: '6.1', imdbVotes: '1,204', Ratings: [] }),
    { i: 'tt1', imdb: 6.1, votes: 1204 },
  );
  // A Rotten Tomatoes score of 0% is a score.
  assert.deepEqual(
    parseOmdb({ Response: 'True', imdbID: 'tt2', imdbRating: 'N/A', imdbVotes: 'N/A', Ratings: [{ Source: 'Rotten Tomatoes', Value: '0%' }] }),
    { i: 'tt2', rt: 0 },
  );
});

test('an IMDb rating from a handful of votes is left out', () => {
  assert.equal(parseOmdb({ Response: 'True', imdbID: 'tt4', imdbRating: '5.0', imdbVotes: '9', Ratings: [] }), null);
});

test('a film not out yet, or not found, has no scores', () => {
  assert.equal(parseOmdb({ Response: 'True', imdbID: 'tt3', imdbRating: 'N/A', imdbVotes: 'N/A', Ratings: [] }), null);
  assert.equal(parseOmdb({ Response: 'False', Error: 'Incorrect IMDb ID.' }), null);
});
