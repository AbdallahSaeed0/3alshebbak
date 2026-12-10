-- IMDb, Rotten Tomatoes and Metacritic scores for each film, from OMDb,
-- shown on the film page beside TMDB's rating. Filled by the pipeline
-- (src/tmdb.ts, Tmdb.omdb), refreshed daily.

alter table shebbak.movies
  add column if not exists ratings jsonb;

comment on column shebbak.movies.ratings is
  'From OMDb: {i: IMDb id, imdb: rating /10, votes, rt: Rotten Tomatoes %, mc: Metacritic /100}; a score is absent when that site has none. Null when OMDb has no score.';
