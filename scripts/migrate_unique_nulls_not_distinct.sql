-- Make tag and group identifiers unique among root entries, too.
--
-- UNIQUE (identifier, parent) treats NULL parents as distinct, so two
-- top-level tags (or groups) could share an identifier. NULLS NOT DISTINCT
-- (PostgreSQL 15+) closes that gap; siblings below a parent were already
-- unique.
--
-- Existing duplicate root identifiers are reported and abort the migration;
-- rename or merge them first. The whole migration runs in one transaction
-- and can be re-run safely.
--
-- Usage: psql -U sb -d <database> -p 5432 -f scripts/migrate_unique_nulls_not_distinct.sql

BEGIN;

DO $$
DECLARE
  duplicates text;
BEGIN
  SELECT string_agg(format('%s %L (ids %s)', kind, identifier, ids), '; ')
    INTO duplicates
    FROM (
      SELECT 'tag' AS kind, identifier, string_agg(id::text, ', ') AS ids
        FROM tags WHERE parent IS NULL
        GROUP BY identifier HAVING count(*) > 1
      UNION ALL
      SELECT 'group', identifier, string_agg(id::text, ', ')
        FROM groups WHERE parent IS NULL
        GROUP BY identifier HAVING count(*) > 1
    ) d;
  IF duplicates IS NOT NULL THEN
    RAISE EXCEPTION 'Duplicate root identifiers, resolve them first: %',
      duplicates;
  END IF;
END
$$;

ALTER TABLE public.tags
  DROP CONSTRAINT IF EXISTS tags_uq,
  ADD CONSTRAINT tags_uq UNIQUE NULLS NOT DISTINCT (identifier, parent);

ALTER TABLE public.groups
  DROP CONSTRAINT IF EXISTS groups_uq,
  ADD CONSTRAINT groups_uq UNIQUE NULLS NOT DISTINCT (identifier, parent);

COMMIT;
