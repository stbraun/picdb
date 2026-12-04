-- Add flags: up to five tags, each with a color, mark the pictures and
-- groups they are assigned to.
--
-- Only creates what is missing, so it can be re-run safely. The whole
-- migration runs in one transaction.
--
-- Usage: psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_tag_flags.sql

BEGIN;

-- Table: public.tag_flags
-- Flagged tags of this database: color is a name (red, orange, ...),
-- position the order of the stars. At most five (checked by the app).

CREATE TABLE IF NOT EXISTS public.tag_flags
(
  tag integer NOT NULL,
  color text NOT NULL,
  position integer NOT NULL,
  CONSTRAINT tag_flags_primary_key PRIMARY KEY (tag),
  CONSTRAINT tag_flags_tag_fk FOREIGN KEY (tag)
  REFERENCES public.tags (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
);
ALTER TABLE public.tag_flags
OWNER TO sb;

COMMIT;
