-- Seed pictest with synthetic pictures and tags for the picture-list
-- benchmark (PicDBListBench). Everything uses UT_ identifiers, so
-- test/cleardb.sql removes it again. Paths do not exist on disk.
--
-- Usage (from the repository root; count defaults to 20000):
--   psql -U sb -d pictest -p 5432 -v count=20000 -f swift/Scripts/seed_bench_pictest.sql
--   ... run the benchmark ...
--   psql -U sb -d pictest -p 5432 -f test/cleardb.sql

\set ON_ERROR_STOP on
\if :{?count}
\else
  \set count 20000
\endif

BEGIN;

-- Refuse to run anywhere but the test database.
DO $$
BEGIN
  IF current_database() <> 'pictest' THEN
    RAISE EXCEPTION 'seed_bench_pictest.sql only runs on pictest, not %',
      current_database();
  END IF;
END
$$;

INSERT INTO tags (identifier, description, parent)
VALUES ('UT_B_root', 'benchmark root tag', NULL);

INSERT INTO tags (identifier, description, parent)
SELECT format('UT_B_tag_%s', lpad(n::text, 2, '0')), 'benchmark tag',
       (SELECT id FROM tags WHERE identifier = 'UT_B_root' AND parent IS NULL)
FROM generate_series(1, 20) AS n;

INSERT INTO pictures (identifier, path, description, hash)
SELECT format('UT_B_%s.jpg', lpad(n::text, 6, '0')),
       format('/UT/bench/folder_%s/UT_B_%s.jpg', lpad((n / 250)::text, 3, '0'),
              lpad(n::text, 6, '0')),
       CASE WHEN n % 3 = 0 THEN NULL ELSE format('benchmark picture %s', n) END,
       md5(n::text)
FROM generate_series(1, :count) AS n;

-- Every picture gets the root (implied ancestor) and one to three child tags.
INSERT INTO picture2tag (picture, tag)
SELECT p.id, (SELECT id FROM tags WHERE identifier = 'UT_B_root' AND parent IS NULL)
FROM pictures p WHERE p.identifier LIKE 'UT\_B\_%';

INSERT INTO picture2tag (picture, tag)
SELECT DISTINCT p.id, t.id
FROM pictures p
CROSS JOIN LATERAL generate_series(0, p.id % 3) AS k
JOIN tags t ON t.identifier = format('UT_B_tag_%s', lpad((1 + (p.id + k * 7) % 20)::text, 2, '0'))
WHERE p.identifier LIKE 'UT\_B\_%';

COMMIT;

SELECT count(*) AS seeded_pictures FROM pictures WHERE identifier LIKE 'UT\_B\_%';
