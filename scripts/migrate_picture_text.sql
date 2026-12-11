-- Add the text recognized in pictures (filter field Text, editor row Text).
--
-- Only creates what is missing, so it can be re-run safely. The whole
-- migration runs in one transaction. Fill the table for registered
-- pictures afterwards with: picdb-tool recognize-text <database>
--
-- Usage: psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_picture_text.sql

BEGIN;

-- Table: public.picture_text
-- Text recognized in pictures (Apple Vision, on the Mac). text is '' when
-- the picture was analyzed and has no text. stamp tells the analyzed
-- version of the file, recognizer the version of the recognition. Filled on
-- import, by Recalculate Hash and Modified Files, when a picture is
-- selected, and for existing pictures by picdb-tool recognize-text.

CREATE TABLE IF NOT EXISTS public.picture_text
(
  picture integer NOT NULL,
  recognizer text NOT NULL,
  stamp text NOT NULL,
  text text NOT NULL,
  CONSTRAINT picture_text_primary_key PRIMARY KEY (picture),
  CONSTRAINT picture_text_picture_fk FOREIGN KEY (picture)
  REFERENCES public.pictures (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
);
ALTER TABLE public.picture_text
OWNER TO sb;

COMMIT;
