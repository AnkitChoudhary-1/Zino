-- Seed + EXPLAIN ANALYZE helper for post counters (021) and pg_trgm search (022).
-- Run ONLY against a disposable test database:
--   psql "$TEST_DATABASE_URL" -f backend/scripts/bench_explain.sql

\echo '=== Post list BEFORE denormalized counters (correlated subqueries) ==='
EXPLAIN ANALYZE
SELECT p.id, p.caption, p.created_at,
  (SELECT count(*) FROM post_likes pl WHERE pl.post_id = p.id),
  (SELECT count(*) FROM comments c WHERE c.post_id = p.id),
  (SELECT count(*) FROM post_shares ps WHERE ps.post_id = p.id)
FROM posts p
ORDER BY p.created_at DESC, p.id DESC
LIMIT 20;

\echo '=== Post list AFTER denormalized counters (columns on posts) ==='
EXPLAIN ANALYZE
SELECT p.id, p.caption, p.created_at,
  p.like_count::bigint,
  p.comment_count::bigint,
  p.share_count::bigint
FROM posts p
ORDER BY p.created_at DESC, p.id DESC
LIMIT 20;

\echo '=== User search with pg_trgm GIN indexes ==='
EXPLAIN ANALYZE
SELECT p.user_id, p.username, p.display_name
FROM profiles p
WHERE lower(p.username::text) LIKE '%user\_1%' ESCAPE '\'
   OR lower(p.display_name) LIKE '%user\_1%' ESCAPE '\'
LIMIT 20;
