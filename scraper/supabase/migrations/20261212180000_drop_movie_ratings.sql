-- IMDb, Rotten Tomatoes and Metacritic scores were taken out of the app and
-- the pipeline (they came from OMDb): the column added by
-- 20261210090000_movie_ratings.sql goes too. The app reads movies with
-- select=*, so installed copies that still know the column just see none.
alter table shebbak.movies
  drop column if exists ratings;
