-- Add the missing foreign keys to picture2tag and picture2group.
--
-- Databases created before these constraints existed may contain orphaned
-- assignment rows (pointing at deleted pictures, tags, or groups). They are
-- invisible to the application but block the constraints, so they are
-- removed first. The whole migration runs in one transaction and can be
-- re-run safely.
--
-- Usage: psql -U sb -d <database> -p 5432 -f scripts/migrate_join_table_fks.sql

BEGIN;

DELETE FROM picture2tag x
WHERE NOT EXISTS (SELECT 1 FROM pictures p WHERE p.id = x.picture)
   OR NOT EXISTS (SELECT 1 FROM tags t WHERE t.id = x.tag);

DELETE FROM picture2group x
WHERE NOT EXISTS (SELECT 1 FROM pictures p WHERE p.id = x.picture)
   OR NOT EXISTS (SELECT 1 FROM groups g WHERE g.id = x."group");

ALTER TABLE public.picture2tag
  DROP CONSTRAINT IF EXISTS p2t_picture_fk,
  DROP CONSTRAINT IF EXISTS p2t_tag_fk,
  ADD CONSTRAINT p2t_picture_fk FOREIGN KEY (picture)
  REFERENCES public.pictures (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE,
  ADD CONSTRAINT p2t_tag_fk FOREIGN KEY (tag)
  REFERENCES public.tags (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE;

ALTER TABLE public.picture2group
  DROP CONSTRAINT IF EXISTS p2g_picture_fk,
  DROP CONSTRAINT IF EXISTS p2g_group_fk,
  ADD CONSTRAINT p2g_picture_fk FOREIGN KEY (picture)
  REFERENCES public.pictures (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE,
  ADD CONSTRAINT p2g_group_fk FOREIGN KEY ("group")
  REFERENCES public.groups (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE;

COMMIT;
